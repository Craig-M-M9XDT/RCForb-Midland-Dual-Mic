#ifndef RCFORB_SPEEX_H
#define RCFORB_SPEEX_H
#include <stdint.h>
void *rc_speex_decoder_create(void);
void rc_speex_decoder_destroy(void *decoder);
int rc_speex_decode(void *decoder, const uint8_t *data, int length, int16_t *pcm, int capacity);
void *rc_speex_encoder_create(void);
void rc_speex_encoder_destroy(void *encoder);
int rc_speex_encode(void *encoder, int16_t *pcm, int samples, uint8_t *data, int capacity);
#endif
