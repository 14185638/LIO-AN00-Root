#include <stdio.h>
#include <fcntl.h>
#include <sys/ioctl.h>
#include <errno.h>
#include <string.h>
#include <unistd.h>
#include <stdlib.h>

static FILE *out;

static void dump(const char *tag, const char *path) {
  errno = 0;
  int fd = open(path, O_RDWR | O_CLOEXEC);
  fprintf(out, "[selftest] open(%s) = %d errno=%d\n", path, fd, fd < 0 ? errno : 0);
  if (fd < 0) return;
  char name[256];
  memset(name, 0, sizeof(name));
  strcpy(name, "ZZ");
  unsigned cmds[] = {0x00007701u, 0x41007701u, 0x40087701u, 0x40087702u,
                     0x80087702u, 0x40087703u, 0x40087705u, 0x40087706u};
  const char *lbl[] = {"_IO(77,1)", "_IOW(77,1,256)", "_IOW(77,1,8)",
                       "_IOW(77,2,8)", "_IOR(77,2,8)", "_IOW(77,3,8)",
                       "_IOW(77,5,8)", "_IOW(77,6,8)"};
  for (unsigned k = 0; k < sizeof(cmds) / sizeof(cmds[0]); k++) {
    errno = 0;
    int r = ioctl(fd, cmds[k], name);
    int e = errno;
    fprintf(out, "[selftest]   %s %08x %-16s = %d errno=%d\n", tag, cmds[k], lbl[k], r, r < 0 ? e : 0);
    if (r == 0) {
      char buf[256];
      memset(buf, 0, sizeof(buf));
      errno = 0;
      int r2 = ioctl(fd, 0x81007702u, buf);
      fprintf(out, "[selftest]     GETNAME = %d errno=%d out='%.32s'\n", r2, r2 < 0 ? errno : 0, buf);
    }
  }
  close(fd);
}

__attribute__((constructor)) static void t(void) {
  out = fopen("/data/local/tmp/selftest.out", "w");
  if (!out) out = stderr;
  char bid[128] = {0};
  int fd = open("/proc/sys/kernel/random/boot_id", O_RDONLY | O_CLOEXEC);
  if (fd >= 0) {
    ssize_t n = read(fd, bid, sizeof(bid) - 1);
    close(fd);
    if (n > 0) { bid[n] = 0; bid[strcspn(bid, "\r\n")] = 0; }
  }
  fprintf(out, "[selftest] boot_id='%s'\n", bid);
  char p1[256];
  snprintf(p1, sizeof(p1), "/dev/ashmem%s", bid);
  dump("bid", p1);
  dump("plain", "/dev/ashmem");
  fflush(out);
  fclose(out);
  _exit(0);
}
