// SPDX-License-Identifier: GPL-2.0
/*
 * NovaGKI QEMU boot test: check the unicode bypass fix inside the VM.
 *
 * Android's shared storage is casefolded (case-insensitive) ext4 or f2fs.
 * Stock kernels drop "ignorable" code points such as U+200B (zero-width
 * space) when they casefold a name, so "Android<U+200B>/data" names the real
 * Android/data and gets past the checks that keep apps out of it. NovaGKI's
 * unicode_bypass_fix patches keep those code points.
 *
 * scripts/qemu-init.sh mounts an empty casefolded ext4 image (made by
 * scripts/qemu-boot-test.sh) at /mnt and runs this. It makes a casefolded
 * directory with Android/data in it, then checks that:
 *   - a lookup in another case (ANDROID/DATA) finds it, so casefolding works
 *     and the checks below mean something;
 *   - Android<U+200B>/data and Android<U+200D>/data don't;
 *   - Android<U+200D> can be made as a name of its own.
 * It prints "CASEFOLD-TEST: PASS ..." or "CASEFOLD-TEST: FAIL <step> (<errno>)".
 *
 * Freestanding (raw syscalls, no libc), built like ntsync-test.c:
 *   clang --target=aarch64-linux-gnu -O2 -static -nostdlib -ffreestanding \
 *     -fno-builtin -fno-stack-protector -fno-pic -fuse-ld=lld \
 *     -Wl,-e,_start -o casefold-test casefold-test.c
 */

#define SYS_mkdirat	34
#define SYS_ioctl	29
#define SYS_openat	56
#define SYS_close	57
#define SYS_write	64
#define SYS_newfstatat	79
#define SYS_exit	93
#define AT_FDCWD	-100
#define O_RDONLY	0
#define O_DIRECTORY	040000
#define O_CLOEXEC	02000000
#define ENOENT		2

/* include/uapi/linux/fs.h: _IOR('f', 1, long) and _IOW('f', 2, long) */
#define FS_IOC_GETFLAGS	((2UL << 30) | (8UL << 16) | ('f' << 8) | 1)
#define FS_IOC_SETFLAGS	((1UL << 30) | (8UL << 16) | ('f' << 8) | 2)
#define FS_CASEFOLD_FL	0x40000000

#define DIR		"/mnt/cf"
#define ZWSP		"\xe2\x80\x8b"	/* U+200B zero-width space */
#define ZWJ		"\xe2\x80\x8d"	/* U+200D zero-width joiner */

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
	out("CASEFOLD-TEST: FAIL ");
	out(step);
	if (ret) {
		out(" (");
		out_num(ret);
		out(")");
	}
	out("\n");
	return 1;
}

static long mkdir(const char *path)
{
	return sys(SYS_mkdirat, AT_FDCWD, (long)path, 0755, 0);
}

/* 0 if path exists, else -errno */
static long exists(const char *path)
{
	long st[32];	/* struct stat is 128 bytes on arm64 */

	return sys(SYS_newfstatat, AT_FDCWD, (long)path, (long)st, 0);
}

static int run(void)
{
	long dir, ret;
	int flags = 0;

	/* A casefolded directory: the flag can only be set while it's empty */
	ret = mkdir(DIR);
	if (ret < 0)
		return fail("make " DIR, ret);
	dir = sys(SYS_openat, AT_FDCWD, (long)DIR, O_RDONLY | O_DIRECTORY | O_CLOEXEC, 0);
	if (dir < 0)
		return fail("open " DIR, dir);
	ret = sys(SYS_ioctl, dir, FS_IOC_GETFLAGS, (long)&flags, 0);
	if (ret < 0)
		return fail("read the directory's flags", ret);
	flags |= FS_CASEFOLD_FL;
	ret = sys(SYS_ioctl, dir, FS_IOC_SETFLAGS, (long)&flags, 0);
	if (ret < 0)
		return fail("make the directory casefolded", ret);
	sys(SYS_close, dir, 0, 0, 0);

	ret = mkdir(DIR "/Android");
	if (ret == 0)
		ret = mkdir(DIR "/Android/data");
	if (ret < 0)
		return fail("make Android/data", ret);

	ret = exists(DIR "/ANDROID/DATA");
	if (ret < 0)
		return fail("casefolding doesn't work: ANDROID/DATA isn't found", ret);

	ret = exists(DIR "/Android" ZWSP "/data");
	if (ret == 0)
		return fail("Android<U+200B>/data finds Android/data: the zero-width bypass works", 0);
	if (ret != -ENOENT)
		return fail("look up Android<U+200B>/data", ret);
	ret = exists(DIR "/Android" ZWJ "/data");
	if (ret == 0)
		return fail("Android<U+200D>/data finds Android/data: the zero-width bypass works", 0);
	if (ret != -ENOENT)
		return fail("look up Android<U+200D>/data", ret);

	ret = mkdir(DIR "/Android" ZWJ);
	if (ret < 0)
		return fail("make Android<U+200D> next to Android", ret);

	out("CASEFOLD-TEST: PASS ANDROID/DATA finds Android/data; Android<U+200B>/data and Android<U+200D>/data don't\n");
	return 0;
}

__attribute__((noreturn)) void _start(void)
{
	sys(SYS_exit, run(), 0, 0, 0);
	for (;;)
		;
}
