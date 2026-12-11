//
//  speex_shim.c
//  CSpeex
//
//  See speex_shim.h. `speex_decoder_ctl` is variadic, so every control request
//  used by the Swift decoder gets a small fixed-signature wrapper here.
//

#include "speex_shim.h"

void *od_speex_decoder_new(int mode, int enhance, int *frame_size)
{
    const SpeexMode *speex_mode = speex_lib_get_mode(mode);
    if (!speex_mode)
        return NULL;

    void *state = speex_decoder_init(speex_mode);
    if (!state)
        return NULL;

    int enh = enhance ? 1 : 0;
    speex_decoder_ctl(state, SPEEX_SET_ENH, &enh);

    int samples_per_frame = 0;
    speex_decoder_ctl(state, SPEEX_GET_FRAME_SIZE, &samples_per_frame);
    if (frame_size)
        *frame_size = samples_per_frame;

    return state;
}

int od_speex_decoder_enable_stereo(void *state, SpeexStereoState *stereo)
{
    if (!state || !stereo)
        return -1;

    SpeexCallback callback;
    callback.callback_id = SPEEX_INBAND_STEREO;
    callback.func = speex_std_stereo_request_handler;
    callback.data = stereo;
    callback.reserved1 = NULL;
    callback.reserved2 = 0;
    return speex_decoder_ctl(state, SPEEX_SET_HANDLER, &callback);
}

int od_speex_decoder_lookahead(void *state)
{
    int lookahead = 0;
    if (state)
        speex_decoder_ctl(state, SPEEX_GET_LOOKAHEAD, &lookahead);
    return lookahead;
}

int od_speex_decode_frame(void *state, SpeexBits *bits, spx_int16_t *out)
{
    if (!state)
        return -2;
    return speex_decode_int(state, bits, out);
}

void od_speex_decoder_free(void *state)
{
    if (state)
        speex_decoder_destroy(state);
}
