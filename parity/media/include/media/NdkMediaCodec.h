// the ndk's media api for the host, which has none: setDataSourceFd refuses every file, so nothing past it runs
#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/types.h>

typedef struct AMediaCodec AMediaCodec;
typedef struct AMediaExtractor AMediaExtractor;
typedef struct AMediaFormat AMediaFormat;
typedef struct {
  int32_t offset, size;
  int64_t presentationTimeUs;
  uint32_t flags;
} AMediaCodecBufferInfo;
enum { AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM = 4, AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED = -2 };

#define WEAK __attribute__((weak))
#define NEVER(type, name, ...) WEAK type name(__VA_ARGS__) { abort(); }
WEAK const char *AMEDIAFORMAT_KEY_MIME = "mime", *AMEDIAFORMAT_KEY_CHANNEL_COUNT = "channel-count",
             *AMEDIAFORMAT_KEY_SAMPLE_RATE = "sample-rate", *AMEDIAFORMAT_KEY_DURATION = "durationUs";
WEAK AMediaExtractor *AMediaExtractor_new(void) { return (AMediaExtractor *)8; }
WEAK int AMediaExtractor_delete(AMediaExtractor *e) { return 0; }
WEAK int AMediaExtractor_setDataSourceFd(AMediaExtractor *e, int fd, int64_t offset, int64_t length) { return -10000; }
NEVER(size_t, AMediaExtractor_getTrackCount, AMediaExtractor *e)
NEVER(AMediaFormat *, AMediaExtractor_getTrackFormat, AMediaExtractor *e, size_t i)
NEVER(int, AMediaExtractor_selectTrack, AMediaExtractor *e, size_t i)
NEVER(ssize_t, AMediaExtractor_readSampleData, AMediaExtractor *e, uint8_t *b, size_t n)
NEVER(int64_t, AMediaExtractor_getSampleTime, AMediaExtractor *e)
NEVER(bool, AMediaExtractor_advance, AMediaExtractor *e)
NEVER(bool, AMediaFormat_getString, AMediaFormat *f, const char *k, const char **v)
NEVER(bool, AMediaFormat_getInt32, AMediaFormat *f, const char *k, int32_t *v)
NEVER(bool, AMediaFormat_getInt64, AMediaFormat *f, const char *k, int64_t *v)
NEVER(int, AMediaFormat_delete, AMediaFormat *f)
NEVER(AMediaCodec *, AMediaCodec_createDecoderByType, const char *mime)
NEVER(int, AMediaCodec_configure, AMediaCodec *c, const AMediaFormat *f, void *s, void *k, uint32_t flags)
NEVER(int, AMediaCodec_start, AMediaCodec *c)
NEVER(int, AMediaCodec_stop, AMediaCodec *c)
NEVER(int, AMediaCodec_delete, AMediaCodec *c)
NEVER(ssize_t, AMediaCodec_dequeueInputBuffer, AMediaCodec *c, int64_t t)
NEVER(uint8_t *, AMediaCodec_getInputBuffer, AMediaCodec *c, size_t i, size_t *n)
NEVER(int, AMediaCodec_queueInputBuffer, AMediaCodec *c, size_t i, off_t o, size_t n, uint64_t t, uint32_t f)
NEVER(ssize_t, AMediaCodec_dequeueOutputBuffer, AMediaCodec *c, AMediaCodecBufferInfo *info, int64_t t)
NEVER(uint8_t *, AMediaCodec_getOutputBuffer, AMediaCodec *c, size_t i, size_t *n)
NEVER(int, AMediaCodec_releaseOutputBuffer, AMediaCodec *c, size_t i, bool render)
NEVER(AMediaFormat *, AMediaCodec_getOutputFormat, AMediaCodec *c)
