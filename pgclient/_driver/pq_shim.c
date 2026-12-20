#include <libpq-fe.h>
#include <string.h>
#include <stdlib.h>

/*
 * lib_pq C shim.
 *
 * Nonblocking libpq only. Every blocking call (PQexec, PQconnectdb,
 * PQsetdbLogin, PQreset, PQprepare, PQdescribePrepared, PQrequestCancel,
 * PQcancelBlocking) is forbidden by the package constraints and is not used
 * here. PGconn, PGresult and PGcancelConn stay opaque; this shim returns them
 * as void* and exposes only the accessors listed in design.md.
 */

/*
 * Nonblocking connection.
 * PQconnectStartParams takes NULL-terminated keyword/value arrays. We accept a
 * conninfo string instead and use PQconnectStart, which parses it. Both are
 * nonblocking; PQconnectPoll drives the state machine.
 */

void *pq_connect_start(const char *conninfo) {
  if (!conninfo) return NULL;
  return (void *)PQconnectStart(conninfo);
}

int pq_connect_poll(void *conn) {
  if (!conn) return PGRES_POLLING_FAILED;
  return (int)PQconnectPoll((PGconn *)conn);
}

int pq_status(const void *conn) {
  if (!conn) return CONNECTION_BAD;
  return (int)PQstatus((const PGconn *)conn);
}

int pq_setnonblocking(void *conn, int arg) {
  if (!conn) return -1;
  return PQsetnonblocking((PGconn *)conn, arg);
}

int pq_socket(const void *conn) {
  if (!conn) return -1;
  return PQsocket((const PGconn *)conn);
}

void pq_finish(void *conn) {
  if (conn) PQfinish((PGconn *)conn);
}

/*
 * Nonblocking query send.
 */

int pq_send_query(void *conn, const char *query) {
  if (!conn || !query) return 0;
  return PQsendQuery((PGconn *)conn, query);
}

int pq_send_query_params(
    void *conn, const char *command, int n_params,
    const char *const *param_values, const int *param_formats,
    int result_format) {
  if (!conn || !command) return 0;
  return PQsendQueryParams(
      (PGconn *)conn, command, n_params, NULL, param_values, NULL,
      param_formats, result_format);
}

/*
 * Nonblocking input consumption and result retrieval.
 * pq_consume_input returns 1 on no-error. pq_is_busy returns 1 if the next
 * PQgetResult would block. pq_get_result returns the next PGresult or NULL
 * when the command is complete.
 */

int pq_consume_input(void *conn) {
  if (!conn) return 0;
  return PQconsumeInput((PGconn *)conn);
}

int pq_is_busy(void *conn) {
  if (!conn) return 1;
  return PQisBusy((PGconn *)conn);
}

void *pq_get_result(void *conn) {
  if (!conn) return NULL;
  return (void *)PQgetResult((PGconn *)conn);
}

int pq_flush(void *conn) {
  if (!conn) return -1;
  return PQflush((PGconn *)conn);
}

/*
 * Result accessors. Each copies data into a caller-owned buffer where the
 * value is variable-length; status and counts are returned directly.
 */

int pq_result_status(const void *res) {
  if (!res) return PGRES_FATAL_ERROR;
  return (int)PQresultStatus((const PGresult *)res);
}

int pq_ntuples(const void *res) {
  if (!res) return 0;
  return PQntuples((const PGresult *)res);
}

int pq_nfields(const void *res) {
  if (!res) return 0;
  return PQnfields((const PGresult *)res);
}

const char *pq_fname(const void *res, int field_num) {
  if (!res) return NULL;
  return PQfname((const PGresult *)res, field_num);
}

// Returns a malloc'd NUL-terminated copy of the field value, or NULL if the
// field is NULL or out of range. Caller frees with pq_free.
char *pq_getvalue_copy(const void *res, int tup_num, int field_num) {
  if (!res) return NULL;
  if (PQgetisnull((const PGresult *)res, tup_num, field_num)) return NULL;
  int len = PQgetlength((const PGresult *)res, tup_num, field_num);
  const char *src = PQgetvalue((const PGresult *)res, tup_num, field_num);
  if (!src) return NULL;
  char *dst = (char *)malloc((size_t)len + 1);
  if (!dst) return NULL;
  memcpy(dst, src, (size_t)len);
  dst[len] = '\0';
  return dst;
}

int pq_getisnull(const void *res, int tup_num, int field_num) {
  if (!res) return 1;
  return PQgetisnull((const PGresult *)res, tup_num, field_num);
}

int pq_getlength(const void *res, int tup_num, int field_num) {
  if (!res) return 0;
  return PQgetlength((const PGresult *)res, tup_num, field_num);
}

const char *pq_result_error_message(const void *res) {
  if (!res) return "";
  return PQresultErrorMessage((const PGresult *)res);
}

const char *pq_res_status_name(int status) {
  return PQresStatus((ExecStatusType)status);
}

void pq_clear(void *res) {
  if (res) PQclear((PGresult *)res);
}

/*
 * Connection error message. PQerrorMessage returns a libpq-owned buffer valid
 * until the next call on the same connection; we copy it so the caller can
 * hold it safely.
 */

char *pq_error_message_copy(const void *conn) {
  if (!conn) return NULL;
  const char *src = PQerrorMessage((const PGconn *)conn);
  if (!src) return NULL;
  size_t len = strlen(src);
  char *dst = (char *)malloc(len + 1);
  if (!dst) return NULL;
  memcpy(dst, src, len + 1);
  return dst;
}

void pq_free(void *ptr) {
  if (ptr) free(ptr);
}

/*
 * Nonblocking query cancellation.
 * PQcancelCreate builds a cancel handle from the live connection;
 * PQcancelStart/PQcancelPoll drive it; PQcancelSocket gives its fd.
 */

void *pq_cancel_create(void *conn) {
  if (!conn) return NULL;
  return (void *)PQcancelCreate((PGconn *)conn);
}

int pq_cancel_start(void *cancel) {
  if (!cancel) return 0;
  return PQcancelStart((PGcancelConn *)cancel);
}

int pq_cancel_poll(void *cancel) {
  if (!cancel) return PGRES_POLLING_FAILED;
  return (int)PQcancelPoll((PGcancelConn *)cancel);
}

int pq_cancel_socket(const void *cancel) {
  if (!cancel) return -1;
  return PQcancelSocket((const PGcancelConn *)cancel);
}

char *pq_cancel_error_message_copy(const void *cancel) {
  if (!cancel) return NULL;
  const char *src = PQcancelErrorMessage((const PGcancelConn *)cancel);
  if (!src) return NULL;
  size_t len = strlen(src);
  char *dst = (char *)malloc(len + 1);
  if (!dst) return NULL;
  memcpy(dst, src, len + 1);
  return dst;
}

void pq_cancel_finish(void *cancel) {
  if (cancel) PQcancelFinish((PGcancelConn *)cancel);
}
/*
 * Silence libpq's default notice processor, which writes NOTICE messages
 * (e.g. "relation already exists, skipping") straight to stderr. A TUI
 * owns the screen; stray driver output would corrupt it.
 */
static void pq_silent_notice(void *arg, const char *message) {
  (void)arg;
  (void)message;
}

void pq_set_silent_notices(void *conn) {
  if (!conn) return;
  PQsetNoticeProcessor((PGconn *)conn, pq_silent_notice, NULL);
}
