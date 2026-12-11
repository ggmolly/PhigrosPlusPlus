#include <media/NdkMediaCodec.h>

#include "ivorbisfile.h"

_Static_assert(sizeof(OggVorbis_File) == 864 && _Alignof(OggVorbis_File) == 8, "media.zig's OggVorbisFile");
