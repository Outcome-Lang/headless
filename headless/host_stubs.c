/* What the OCaml libraries do not offer the host. */
#include <errno.h>
#include <signal.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <sqlite3.h>
#include <caml/mlvalues.h>
#include <caml/fail.h>

/* SQL of an OL program works on the database it opened and nothing else.
   SQLite asks this function about every statement as it compiles it, however
   it is spelled, and about the ones it runs itself: VACUUM attaches a second
   file, so it is refused with ATTACH. PRAGMAs could lift the host's own
   settings (the size limit, for one); those that only describe a table stay.
   [host_sql] is set around the host's own statements. */
static int host_sql = 0;

static int authorize(void *unused, int action, const char *third, const char *fourth,
                     const char *database, const char *trigger)
{
  static const char *const describing[] = {
    "table_info", "table_xinfo", "index_list", "index_info", "index_xinfo", "foreign_key_list", NULL };
  (void)unused; (void)database; (void)trigger;
  if (host_sql) return SQLITE_OK;
  switch (action) {
  case SQLITE_ATTACH:
  case SQLITE_DETACH:
    return SQLITE_DENY;
  case SQLITE_PRAGMA:
    for (int i = 0; third != NULL && describing[i] != NULL; i++)
      if (sqlite3_stricmp(third, describing[i]) == 0) return SQLITE_OK;
    return SQLITE_DENY;
  case SQLITE_FUNCTION:
    return fourth != NULL && sqlite3_stricmp(fourth, "load_extension") == 0 ? SQLITE_DENY : SQLITE_OK;
  default:
    return SQLITE_OK;
  }
}

static int guard_connection(sqlite3 *db, char **error, const struct sqlite3_api_routines *api)
{
  (void)error; (void)api;
  return sqlite3_set_authorizer(db, authorize, NULL);
}

/* Every connection opened from now on is guarded, from its first statement. */
value ol_sqlite_guard(value unit)
{
  (void)unit;
  if (sqlite3_auto_extension((void (*)(void))guard_connection) != SQLITE_OK)
    caml_failwith("SQLite does not take the host's authorizer");
  return Val_unit;
}

value ol_sqlite_host(value on)
{
  host_sql = Bool_val(on);
  return Val_unit;
}

/* Has this child ended? It is not reaped (WNOWAIT): while its entry is there,
   its number, which is also its process group's, is nobody else's. */
value ol_child_ended(value pid)
{
  siginfo_t info;
  int result;
  info.si_pid = 0;
  do result = waitid(P_PID, (id_t)Long_val(pid), &info, WEXITED | WNOHANG | WNOWAIT);
  while (result == -1 && errno == EINTR);
  return Val_bool(result == -1 || info.si_pid != 0);
}
