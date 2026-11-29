#include "RCForbSpeex.h"
#include "speex/speex.h"
#include "speex/speex_bits.h"
#include <stdlib.h>
typedef struct { void *state; SpeexBits bits; int frame; } RCCodec;
static RCCodec *make_codec(int encode) {
    RCCodec *h=calloc(1,sizeof(*h)); if (!h) return NULL;
    h->state=encode ? speex_encoder_init(&speex_nb_mode) : speex_decoder_init(&speex_nb_mode);
    if (!h->state) { free(h); return NULL; }
    speex_bits_init(&h->bits);
    int v=encode ? 8 : 1;
    if (encode) {
        speex_encoder_ctl(h->state,SPEEX_SET_QUALITY,&v);
        speex_encoder_ctl(h->state,SPEEX_GET_FRAME_SIZE,&h->frame);
    } else {
        speex_decoder_ctl(h->state,SPEEX_SET_ENH,&v);
        speex_decoder_ctl(h->state,SPEEX_GET_FRAME_SIZE,&h->frame);
    }
    if (h->frame != 160) {
        if(encode) speex_encoder_destroy(h->state); else speex_decoder_destroy(h->state);
        speex_bits_destroy(&h->bits); free(h); return NULL;
    }
    return h;
}
void *rc_speex_decoder_create(void) { return make_codec(0); }
void *rc_speex_encoder_create(void) { return make_codec(1); }
void rc_speex_decoder_destroy(void *p) { RCCodec *h=p; if(h){speex_decoder_destroy(h->state);speex_bits_destroy(&h->bits);free(h);} }
void rc_speex_encoder_destroy(void *p) { RCCodec *h=p; if(h){speex_encoder_destroy(h->state);speex_bits_destroy(&h->bits);free(h);} }
int rc_speex_decode(void *p,const uint8_t *data,int n,int16_t *pcm,int capacity) {
    RCCodec *h=p; if(!h||!data||!pcm||n<=0||n>8192||capacity<h->frame) return -1;
    speex_bits_read_from(&h->bits,(char *)data,n);
    int total=0;
    while(speex_bits_remaining(&h->bits)>10 && total+h->frame<=capacity && total<1600) {
        if(speex_decode_int(h->state,&h->bits,pcm+total)!=0) break;
        total+=h->frame;
    }
    return total;
}
int rc_speex_encode(void *p,int16_t *pcm,int samples,uint8_t *data,int capacity) {
    RCCodec *h=p; if(!h||!pcm||!data||samples<160||samples>1600||samples%160||capacity<=0) return -1;
    speex_bits_reset(&h->bits);
    for(int i=0;i<samples;i+=h->frame) speex_encode_int(h->state,pcm+i,&h->bits);
    return speex_bits_write(&h->bits,(char *)data,capacity);
}
