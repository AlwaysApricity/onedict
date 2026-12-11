//
//  speex_shim.h
//  CSpeex
//
//  Tiny non-variadic wrappers around `speex_decoder_ctl`, which is a C
//  variadic function and therefore cannot be called from Swift directly.
//

#ifndef OD_SPEEX_SHIM_H
#define OD_SPEEX_SHIM_H

#include <stddef.h>

#include "speex/speex.h"
#include "speex/speex_bits.h"
#include "speex/speex_callbacks.h"
#include "speex/speex_stereo.h"

#ifdef __cplusplus
extern "C" {
#endif

/// Create a decoder for `mode` (0 = narrowband, 1 = wideband, 2 = ultra-wideband).
/// `enhance` toggles perceptual enhancement. On success the per-frame sample
/// count is written to `frame_size` (may be NULL). Returns NULL on failure.
void *od_speex_decoder_new(int mode, int enhance, int *frame_size);

/// Tell the decoder to expect the in-band stereo callback (nb_channels == 2).
/// `stereo` must stay alive for as long as the decoder is used.
int od_speex_decoder_enable_stereo(void *state, SpeexStereoState *stereo);

/// Samples the encoder prepended that the decoder should discard at the start.
int od_speex_decoder_lookahead(void *state);

/// Decode one frame into `out` (frame_size * channels samples).
/// Returns 0 on success, -1 at end of stream, -2 on a corrupt frame.
int od_speex_decode_frame(void *state, SpeexBits *bits, spx_int16_t *out);

/// Destroy a decoder created by od_speex_decoder_new (NULL-safe).
void od_speex_decoder_free(void *state);

#ifdef __cplusplus
}
#endif

#endif /* OD_SPEEX_SHIM_H */
