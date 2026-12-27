// LD_PRELOAD shim for games played from the shared disk on the laptop.
//
// Wine asks for a filesystem's free space (fstatfs) on almost every file
// operation, and NFS sends each of those questions to the desktop: MK1 made
// about 240 a second while loading and never reached its window. Free space is
// a property of the whole filesystem and a couple of seconds of staleness
// does not matter, so answers are kept per filesystem (st_dev) for
// OMARCHY_NAS_STATFS_TTL_MS (default 2000). fstat/stat stay cheap because the
// share is mounted with long attribute caching.
//
// Build: cc -O2 -shared -fPIC -o libstatfs-cache.so statfs-cache.c -ldl
// and, for 32-bit games (Need for Speed Most Wanted, Underground 2), the same
// with -m32: a preload only loads into processes of its own word size, and
// nas.sh builds both.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/statfs.h>
#include <sys/statvfs.h>
#include <time.h>

#define SLOTS 16

struct slot {
  dev_t dev;
  long long at_ms;
  struct statfs64 fs;
};

static struct slot slots[SLOTS];
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static long long ttl_ms = -1;

static long long now_ms(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (long long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static long long ttl(void) {
  if (ttl_ms < 0) {
    const char *v = getenv("OMARCHY_NAS_STATFS_TTL_MS");
    ttl_ms = v && *v ? atoll(v) : 2000;
  }
  return ttl_ms;
}

static int lookup(dev_t dev, struct statfs64 *out) {
  int hit = 0;
  long long now = now_ms();
  pthread_mutex_lock(&lock);
  for (int i = 0; i < SLOTS; i++) {
    if (slots[i].at_ms && slots[i].dev == dev && now - slots[i].at_ms < ttl()) {
      *out = slots[i].fs;
      hit = 1;
      break;
    }
  }
  pthread_mutex_unlock(&lock);
  return hit;
}

static void store(dev_t dev, const struct statfs64 *fs) {
  long long now = now_ms();
  pthread_mutex_lock(&lock);
  int pick = 0;
  for (int i = 0; i < SLOTS; i++) {
    if (slots[i].dev == dev || !slots[i].at_ms) { pick = i; break; }
    if (slots[i].at_ms < slots[pick].at_ms) pick = i;
  }
  slots[pick].dev = dev;
  slots[pick].at_ms = now;
  slots[pick].fs = *fs;
  pthread_mutex_unlock(&lock);
}

static int real_fstatfs64(int fd, struct statfs64 *buf) {
  static int (*fn)(int, struct statfs64 *);
  if (!fn) fn = dlsym(RTLD_NEXT, "fstatfs64");
  return fn(fd, buf);
}

static int real_statfs64(const char *path, struct statfs64 *buf) {
  static int (*fn)(const char *, struct statfs64 *);
  if (!fn) fn = dlsym(RTLD_NEXT, "statfs64");
  return fn(path, buf);
}

static int cached_fd(int fd, struct statfs64 *buf) {
  struct stat st;
  if (ttl() <= 0 || fstat(fd, &st) != 0) return real_fstatfs64(fd, buf);
  if (lookup(st.st_dev, buf)) return 0;
  int rc = real_fstatfs64(fd, buf);
  if (rc == 0) store(st.st_dev, buf);
  return rc;
}

static int cached_path(const char *path, struct statfs64 *buf) {
  struct stat st;
  if (ttl() <= 0 || stat(path, &st) != 0) return real_statfs64(path, buf);
  if (lookup(st.st_dev, buf)) return 0;
  int rc = real_statfs64(path, buf);
  if (rc == 0) store(st.st_dev, buf);
  return rc;
}

static void to_statfs(const struct statfs64 *in, struct statfs *out) {
  memset(out, 0, sizeof(*out));
  out->f_type = in->f_type;
  out->f_bsize = in->f_bsize;
  out->f_blocks = in->f_blocks;
  out->f_bfree = in->f_bfree;
  out->f_bavail = in->f_bavail;
  out->f_files = in->f_files;
  out->f_ffree = in->f_ffree;
  out->f_fsid = in->f_fsid;
  out->f_namelen = in->f_namelen;
  out->f_frsize = in->f_frsize;
  out->f_flags = in->f_flags;
}

// struct statvfs and struct statvfs64 have the same fields; on 32-bit they
// differ in width, so both are filled by this macro.
#if __GLIBC__ > 2 || (__GLIBC__ == 2 && __GLIBC_MINOR__ >= 39)
#define SET_TYPE(out, in) ((out)->f_type = (in)->f_type) /* glibc 2.39+ carries the type in statvfs too */
#else
#define SET_TYPE(out, in) ((void)0)
#endif
#define FILL_STATVFS(out, in)                                                  \
  do {                                                                         \
    memset((out), 0, sizeof(*(out)));                                          \
    (out)->f_bsize = (in)->f_bsize;                                            \
    (out)->f_frsize = (in)->f_frsize ? (in)->f_frsize : (in)->f_bsize;         \
    (out)->f_blocks = (in)->f_blocks;                                          \
    (out)->f_bfree = (in)->f_bfree;                                            \
    (out)->f_bavail = (in)->f_bavail;                                          \
    (out)->f_files = (in)->f_files;                                            \
    (out)->f_ffree = (in)->f_ffree;                                            \
    (out)->f_favail = (in)->f_ffree;                                           \
    memcpy(&(out)->f_fsid, &(in)->f_fsid,                                      \
           sizeof((out)->f_fsid) < sizeof((in)->f_fsid) ? sizeof((out)->f_fsid) \
                                                        : sizeof((in)->f_fsid)); \
    (out)->f_flag = (in)->f_flags;                                             \
    (out)->f_namemax = (in)->f_namelen;                                        \
    SET_TYPE(out, in);                                                         \
  } while (0)

static void to_statvfs(const struct statfs64 *in, struct statvfs *out) { FILL_STATVFS(out, in); }
static void to_statvfs64(const struct statfs64 *in, struct statvfs64 *out) { FILL_STATVFS(out, in); }

int fstatfs64(int fd, struct statfs64 *buf) { return cached_fd(fd, buf); }
int statfs64(const char *path, struct statfs64 *buf) { return cached_path(path, buf); }

int fstatfs(int fd, struct statfs *buf) {
  struct statfs64 fs;
  int rc = cached_fd(fd, &fs);
  if (rc == 0) to_statfs(&fs, buf);
  return rc;
}

int statfs(const char *path, struct statfs *buf) {
  struct statfs64 fs;
  int rc = cached_path(path, &fs);
  if (rc == 0) to_statfs(&fs, buf);
  return rc;
}

int fstatvfs(int fd, struct statvfs *buf) {
  struct statfs64 fs;
  int rc = cached_fd(fd, &fs);
  if (rc == 0) to_statvfs(&fs, buf);
  return rc;
}

int statvfs(const char *path, struct statvfs *buf) {
  struct statfs64 fs;
  int rc = cached_path(path, &fs);
  if (rc == 0) to_statvfs(&fs, buf);
  return rc;
}

// Separate functions in a 32-bit build (large-file programs call these).
int fstatvfs64(int fd, struct statvfs64 *buf) {
  struct statfs64 fs;
  int rc = cached_fd(fd, &fs);
  if (rc == 0) to_statvfs64(&fs, buf);
  return rc;
}

int statvfs64(const char *path, struct statvfs64 *buf) {
  struct statfs64 fs;
  int rc = cached_path(path, &fs);
  if (rc == 0) to_statvfs64(&fs, buf);
  return rc;
}
