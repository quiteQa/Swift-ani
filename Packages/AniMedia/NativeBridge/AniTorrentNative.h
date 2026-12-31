#ifndef ANI_TORRENT_NATIVE_H
#define ANI_TORRENT_NATIVE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ATSession ATSession;
typedef struct ATSource ATSource;
typedef struct ATTask ATTask;
typedef struct ATFiles ATFiles;
typedef struct ATBytes ATBytes;

typedef struct {
    int64_t wanted, verified, uploaded;
    int32_t download_rate, upload_rate, peers, known_peers, pieces, verified_pieces;
    int32_t metadata, checking, finished, seed;
} ATStatus;

typedef struct {
    uint64_t first_high, first_low, last_high, last_low;
    int32_t ipv6;
} ATBlockedRange;

typedef struct {
    const char *path;
    int32_t index;
    int64_t size, verified;
} ATFile;

const char *at_error(void);
ATSession *at_session_create(void);
void at_session_destroy(ATSession *session);
int32_t at_session_foreground(ATSession *session, int32_t foreground);
int32_t at_session_filter(ATSession *session, const ATBlockedRange *ranges, size_t count);

ATSource *at_source_create(const char *magnet, const void *bytes, size_t size);
void at_source_destroy(ATSource *source);
const char *at_source_hash(const ATSource *source, int32_t v2);
const char *at_source_name(const ATSource *source);
ATTask *at_task_add(ATSession *session, const ATSource *source, const char *directory,
    int32_t connections, const void *resume, size_t resume_size);
int32_t at_task_remove(ATSession *session, ATTask *task);
void at_task_destroy(ATTask *task);

// 0 pauses the task. 1 permits metadata exchange only. 2 enables payload transfer.
int32_t at_task_run(ATTask *task, int32_t mode);
int32_t at_task_status(const ATTask *task, ATStatus *status);
int32_t at_task_prioritize(ATTask *task, const uint8_t *priorities, size_t count);
int32_t at_task_priorities_ready(const ATTask *task, const uint8_t *priorities, size_t count);
ATFiles *at_task_files(const ATTask *task, int32_t include_progress);
size_t at_files_count(const ATFiles *files);
size_t at_files_slot_count(const ATFiles *files);
ATFile at_files_get(const ATFiles *files, size_t index);
void at_files_destroy(ATFiles *files);
int32_t at_task_file_range(ATTask *task, int32_t index, int64_t offset, int64_t length, int32_t prioritize);
int32_t at_task_sequential(ATTask *task, int32_t enabled);

typedef void (*ATTrackerVisitor)(void *context, const char *url, int32_t tier, int32_t verified);
typedef void (*ATPeerVisitor)(void *context, const char *address, uint16_t port, const char *client,
    int32_t progress, int32_t download, int32_t upload);
int32_t at_task_network(const ATTask *task, void *context, ATTrackerVisitor tracker, ATPeerVisitor peer);
int32_t at_task_trackers(ATTask *task, const char *const *urls, size_t count);
int32_t at_task_reannounce(ATTask *task);

ATBytes *at_task_checkpoint(const ATTask *task);
const void *at_bytes_data(const ATBytes *bytes);
size_t at_bytes_size(const ATBytes *bytes);
void at_bytes_destroy(ATBytes *bytes);

#ifdef __cplusplus
}
#endif
#endif
