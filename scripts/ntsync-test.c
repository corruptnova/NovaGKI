// SPDX-License-Identifier: GPL-2.0
/*
 * NovaGKI QEMU boot test: exercise /dev/ntsync inside the VM.
 *
 * A device node alone doesn't show the driver works: 6.12's in-tree NTSync is
 * an early version with only two ioctls. This creates a semaphore, a mutex
 * and an event and waits on them with the ioctls Wine/Proton use (the uapi
 * from Linux 6.14, which NovaGKI's backport provides), and prints
 * "NTSYNC-TEST: PASS ..." or "NTSYNC-TEST: FAIL <step> (<errno>)".
 *
 * Freestanding (raw syscalls, no libc), so any clang can build it for the
 * ramdisk; scripts/qemu-boot-test.sh does:
 *   clang --target=aarch64-linux-gnu -O2 -static -nostdlib -ffreestanding \
 *     -fno-builtin -fno-stack-protector -fno-pic -fuse-ld=lld \
 *     -Wl,-e,_start -o ntsync-test ntsync-test.c
 */

typedef unsigned int u32;
typedef unsigned long long u64;

/* include/uapi/linux/ntsync.h (Linux 6.14) */
struct ntsync_sem_args { u32 count; u32 max; };
struct ntsync_mutex_args { u32 owner; u32 count; };
struct ntsync_event_args { u32 manual; u32 signaled; };
struct ntsync_wait_args {
	u64 timeout; u64 objs; u32 count; u32 index;
	u32 flags; u32 owner; u32 alert; u32 pad;
};

#define IOC(dir, nr, size) (((unsigned long)(dir) << 30) | ((unsigned long)(size) << 16) | ('N' << 8) | (nr))
#define IOW(nr, t)  IOC(1, nr, sizeof(t))
#define IOR(nr, t)  IOC(2, nr, sizeof(t))
#define IOWR(nr, t) IOC(3, nr, sizeof(t))

#define NTSYNC_IOC_CREATE_SEM	IOW(0x80, struct ntsync_sem_args)
#define NTSYNC_IOC_SEM_RELEASE	IOWR(0x81, u32)
#define NTSYNC_IOC_WAIT_ANY	IOWR(0x82, struct ntsync_wait_args)
#define NTSYNC_IOC_WAIT_ALL	IOWR(0x83, struct ntsync_wait_args)
#define NTSYNC_IOC_CREATE_MUTEX	IOW(0x84, struct ntsync_mutex_args)
#define NTSYNC_IOC_MUTEX_UNLOCK	IOWR(0x85, struct ntsync_mutex_args)
#define NTSYNC_IOC_CREATE_EVENT	IOW(0x87, struct ntsync_event_args)
#define NTSYNC_IOC_EVENT_SET	IOR(0x88, u32)
#define NTSYNC_IOC_SEM_READ	IOR(0x8b, struct ntsync_sem_args)

#define SYS_ioctl	29
#define SYS_openat	56
#define SYS_write	64
#define SYS_exit	93
#define AT_FDCWD	-100
#define O_RDWR		02
#define O_CLOEXEC	02000000
#define ETIMEDOUT	110

static long sys(long nr, long a, long b, long c, long d)
{
	register long x8 __asm__("x8") = nr;
	register long x0 __asm__("x0") = a;
	register long x1 __asm__("x1") = b;
	register long x2 __asm__("x2") = c;
	register long x3 __asm__("x3") = d;

	__asm__ volatile("svc #0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2), "r"(x3) : "memory");
	return x0;
}

/* The compiler may turn struct initialisation into calls to these */
void *memset(void *s, int c, unsigned long n)
{
	unsigned char *p = s;

	while (n--)
		*p++ = (unsigned char)c;
	return s;
}

void *memcpy(void *d, const void *s, unsigned long n)
{
	unsigned char *dp = d;
	const unsigned char *sp = s;

	while (n--)
		*dp++ = *sp++;
	return d;
}

static void out(const char *s)
{
	unsigned long n = 0;

	while (s[n])
		n++;
	sys(SYS_write, 1, (long)s, (long)n, 0);
}

static void out_num(long v)
{
	char buf[24];
	int i = sizeof(buf) - 1;
	int neg = v < 0;

	buf[i] = 0;
	if (neg)
		v = -v;
	do {
		buf[--i] = (char)('0' + v % 10);
		v /= 10;
	} while (v && i > 1);
	if (neg)
		buf[--i] = '-';
	out(&buf[i]);
}

static int fail(const char *step, long ret)
{
	out("NTSYNC-TEST: FAIL ");
	out(step);
	out(" (");
	out_num(ret);
	out(")\n");
	return 1;
}

/* Wait on objs without blocking: a timeout of 0 is already past */
static long wait(int dev, unsigned long ioc, u32 *objs, u32 count, u32 owner, u32 *index)
{
	struct ntsync_wait_args args = {
		.timeout = 0, .objs = (u64)(unsigned long)objs, .count = count, .owner = owner,
	};
	long ret = sys(SYS_ioctl, dev, (long)ioc, (long)&args, 0);

	*index = args.index;
	return ret;
}

static int run(void)
{
	struct ntsync_sem_args sem_args = { .count = 0, .max = 2 };
	struct ntsync_mutex_args mutex_args = { .owner = 0, .count = 0 };
	struct ntsync_event_args event_args = { .manual = 1, .signaled = 0 };
	u32 objs[2], val, index;
	long dev, sem, mutex, event, ret;

	dev = sys(SYS_openat, AT_FDCWD, (long)"/dev/ntsync", O_RDWR | O_CLOEXEC, 0);
	if (dev < 0)
		return fail("open /dev/ntsync", dev);

	/* Semaphore: unsignaled, released once, then acquired */
	sem = sys(SYS_ioctl, dev, NTSYNC_IOC_CREATE_SEM, (long)&sem_args, 0);
	if (sem < 0)
		return fail("create semaphore", sem);
	objs[0] = (u32)sem;
	ret = wait((int)dev, NTSYNC_IOC_WAIT_ANY, objs, 1, 0, &index);
	if (ret != -ETIMEDOUT)
		return fail("wait on an unsignaled semaphore should time out", ret);
	val = 1;
	ret = sys(SYS_ioctl, sem, NTSYNC_IOC_SEM_RELEASE, (long)&val, 0);
	if (ret < 0 || val != 0)
		return fail("release semaphore", ret < 0 ? ret : (long)val);
	ret = wait((int)dev, NTSYNC_IOC_WAIT_ANY, objs, 1, 0, &index);
	if (ret < 0 || index != 0)
		return fail("wait-any on a signaled semaphore", ret);
	ret = sys(SYS_ioctl, sem, NTSYNC_IOC_SEM_READ, (long)&sem_args, 0);
	if (ret < 0 || sem_args.count != 0 || sem_args.max != 2)
		return fail("read semaphore after acquiring it", ret < 0 ? ret : (long)sem_args.count);

	/* Mutex: acquired by owner 1234, then unlocked by it */
	mutex = sys(SYS_ioctl, dev, NTSYNC_IOC_CREATE_MUTEX, (long)&mutex_args, 0);
	if (mutex < 0)
		return fail("create mutex", mutex);
	objs[0] = (u32)mutex;
	ret = wait((int)dev, NTSYNC_IOC_WAIT_ANY, objs, 1, 1234, &index);
	if (ret < 0 || index != 0)
		return fail("acquire mutex", ret);
	mutex_args.owner = 1234;
	ret = sys(SYS_ioctl, mutex, NTSYNC_IOC_MUTEX_UNLOCK, (long)&mutex_args, 0);
	if (ret < 0 || mutex_args.count != 1)
		return fail("unlock mutex", ret < 0 ? ret : (long)mutex_args.count);

	/* Manual-reset event: set, then wait-all on it and the free mutex */
	event = sys(SYS_ioctl, dev, NTSYNC_IOC_CREATE_EVENT, (long)&event_args, 0);
	if (event < 0)
		return fail("create event", event);
	ret = sys(SYS_ioctl, event, NTSYNC_IOC_EVENT_SET, (long)&val, 0);
	if (ret < 0 || val != 0)
		return fail("set event", ret < 0 ? ret : (long)val);
	objs[0] = (u32)event;
	objs[1] = (u32)mutex;
	ret = wait((int)dev, NTSYNC_IOC_WAIT_ALL, objs, 2, 1234, &index);
	if (ret < 0)
		return fail("wait-all on an event and a mutex", ret);

	out("NTSYNC-TEST: PASS semaphore, mutex, event, wait-any and wait-all\n");
	return 0;
}

__attribute__((noreturn)) void _start(void)
{
	sys(SYS_exit, run(), 0, 0, 0);
	for (;;)
		;
}
