#ifndef TINCR_H
#define TINCR_H

// Strings are UTF-8. The caller frees returned ones and `*error` with
// tincr_free(). Callbacks run on threads of tincr, their strings are only
// valid until they return. Only `error` and `context` may be NULL.

typedef struct tincr tincr;

// Where the log goes, for all daemons and joins of this process. `log` must
// not call back into tincr.
void tincr_set_log(void (*log)(void *context, const char *line), void *context);

// Runs tincd on the configuration in `dir`. `tunnel` carries raw IP packets,
// one per read and write, and belongs to tincr from here on. `options` has
// lines like `Port=0`, which beat the files. `exited` is called once, when
// tincd has ended, by tincr_stop() or by itself. The log says why. NULL: it
// did not start, and `exited` is not called.
// Ignores SIGPIPE from here on.
tincr *tincr_start(const char *dir, int tunnel, const char *options,
                   void (*exited)(void *context), void *context,
                   char **error);

// A control request without its leading `18`, such as `10 wifi`. The reply
// has the lines tincd sent, the last one being `18 REQUEST RESULT`. NULL if
// tincd does not answer within 5 seconds.
char *tincr_request(tincr *daemon, const char *request);

// Stops tincd, waits until it has ended and frees `daemon`. Not from a
// callback, and not while tincr_request() runs.
void tincr_stop(tincr *daemon);

// Joins a network with `HOST[:PORT]/SLUG` and writes the configuration to
// `dir`. Takes up to a minute. Call it again with the same `dir` and `url` to
// go on after an error. Returns 0, or as `tinc join`: 2 unreachable,
// 3 refused, 1 for anything else.
int tincr_join(const char *dir, const char *url, char **error);

void tincr_free(char *string);

#endif
