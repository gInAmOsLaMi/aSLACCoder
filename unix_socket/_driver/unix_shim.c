#define _GNU_SOURCE
#include <sys/socket.h>
#include <sys/un.h>
#include <fcntl.h>
#include <unistd.h>
#include <string.h>
#include <errno.h>
#include <stddef.h>

/*
 * unix_socket C shim.
 *
 * Raw AF_UNIX socket syscalls only. No TCP, no IP address family. Sockets are
 * created nonblocking (SOCK_NONBLOCK) so the driver can register the fd with
 * Pony ASIO and never block a scheduler thread. sockaddr_un is built here and
 * never crosses the boundary; the driver passes raw path/abstract bytes.
 *
 * Address forms:
 *   - pathname: sun_path holds the NUL-terminated path within 108 bytes.
 *   - abstract: sun_path[0] == 0 and the name follows with no trailing NUL;
 *     the length is passed explicitly so embedded NULs are preserved.
 */

// Create a nonblocking AF_UNIX socket of the given type. Returns the fd or a
// negative errno-encoded value. sock_type is SOCK_STREAM/DGRAM/SEQPACKET.
long unix_socket_create(int sock_type) {
  int flags = SOCK_NONBLOCK;
#ifdef SOCK_CLOEXEC
  flags |= SOCK_CLOEXEC;
#endif
  int fd = socket(AF_UNIX, sock_type | flags, 0);
  if (fd < 0) {
    return -errno;
  }
  return fd;
}

// Bind a pathname socket. path must be NUL-terminated and fit in 107 bytes
// plus the terminator. Returns 0 on success or a negative errno.
long unix_bind_path(int fd, const char *path) {
  struct sockaddr_un addr;
  memset(&addr, 0, sizeof(addr));
  addr.sun_family = AF_UNIX;
  size_t len = strlen(path);
  if (len > sizeof(addr.sun_path) - 1) {
    return -ENAMETOOLONG;
  }
  memcpy(addr.sun_path, path, len + 1);
  socklen_t addrlen = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + len + 1);
  if (bind(fd, (struct sockaddr *)&addr, addrlen) < 0) {
    return -errno;
  }
  return 0;
}

// Bind an abstract socket. The name is `name_len` bytes starting with a NUL
// byte already present in buf[0]. No trailing NUL is added. Returns 0 or a
// negative errno.
long unix_bind_abstract(int fd, const char *buf, int name_len) {
  struct sockaddr_un addr;
  memset(&addr, 0, sizeof(addr));
  addr.sun_family = AF_UNIX;
  // buf[0] is the leading NUL; copy name_len bytes into sun_path.
  if (name_len < 1 || (size_t)name_len > sizeof(addr.sun_path)) {
    return -EINVAL;
  }
  memcpy(addr.sun_path, buf, (size_t)name_len);
  socklen_t addrlen =
      (socklen_t)(offsetof(struct sockaddr_un, sun_path) + name_len);
  if (bind(fd, (struct sockaddr *)&addr, addrlen) < 0) {
    return -errno;
  }
  return 0;
}

// Listen on a bound socket. backlog is the listen queue depth.
long unix_listen(int fd, int backlog) {
  if (listen(fd, backlog) < 0) {
    return -errno;
  }
  return 0;
}

// Connect to a pathname socket. Returns 0 on success, or a negative errno.
// EINTR/EAGAIN/EINPROGRESS are surfaced as-is so the driver can retry via ASIO.
long unix_connect_path(int fd, const char *path) {
  struct sockaddr_un addr;
  memset(&addr, 0, sizeof(addr));
  addr.sun_family = AF_UNIX;
  size_t len = strlen(path);
  if (len > sizeof(addr.sun_path) - 1) {
    return -ENAMETOOLONG;
  }
  memcpy(addr.sun_path, path, len + 1);
  socklen_t addrlen = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + len + 1);
  if (connect(fd, (struct sockaddr *)&addr, addrlen) < 0) {
    return -errno;
  }
  return 0;
}

// Connect to an abstract socket. name_len bytes from buf (buf[0] is NUL).
long unix_connect_abstract(int fd, const char *buf, int name_len) {
  struct sockaddr_un addr;
  memset(&addr, 0, sizeof(addr));
  addr.sun_family = AF_UNIX;
  if (name_len < 1 || (size_t)name_len > sizeof(addr.sun_path)) {
    return -EINVAL;
  }
  memcpy(addr.sun_path, buf, (size_t)name_len);
  socklen_t addrlen =
      (socklen_t)(offsetof(struct sockaddr_un, sun_path) + name_len);
  if (connect(fd, (struct sockaddr *)&addr, addrlen) < 0) {
    return -errno;
  }
  return 0;
}

// Accept a pending connection. Returns the new client fd or a negative errno.
// EAGAIN/EWOULDBLOCK means no pending connection; the driver retries on ASIO.
long unix_accept(int fd) {
  int client = accept4(fd, NULL, NULL, SOCK_NONBLOCK | SOCK_CLOEXEC);
  if (client < 0) {
    return -errno;
  }
  return client;
}

// Send up to len bytes from buf. Returns bytes sent or a negative errno.
long unix_send(int fd, const void *buf, int len) {
  ssize_t n = send(fd, buf, (size_t)len, 0);
  if (n < 0) {
    return -errno;
  }
  return (long)n;
}

// Receive up to len bytes into buf. Returns bytes received (0 means peer
// closed) or a negative errno.
long unix_recv(int fd, void *buf, int len) {
  ssize_t n = recv(fd, buf, (size_t)len, 0);
  if (n < 0) {
    return -errno;
  }
  return (long)n;
}

// Close a socket fd. Returns 0 or a negative errno.
long unix_close(int fd) {
  if (close(fd) < 0) {
    return -errno;
  }
  return 0;
}

// Remove a pathname socket file before bind. Ignores missing files.
long unix_unlink_path(const char *path) {
  if (unlink(path) < 0) {
    return -errno;
  }
  return 0;
}

// Last errno as a positive value, for error text construction.
int unix_errno() {
  return errno;
}