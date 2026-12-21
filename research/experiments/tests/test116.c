#define main test_entry
#include "../../../solution/linux/kernels/compute116.c"
#undef main
#include <stdarg.h>
int __wrap_ioctl(int device,unsigned long cmd,...){
    (void)device;
    if(cmd!=DRM_IOCTL_AMDXDNA_GET_INFO)return -1;
    va_list ap; va_start(ap,cmd);
    struct amdxdna_drm_get_info *a=va_arg(ap,struct amdxdna_drm_get_info*);
    va_end(ap);
    if(a->param==DRM_AMDXDNA_QUERY_AIE_METADATA){
        struct amdxdna_drm_query_aie_metadata *m=(void*)a->buffer;
        m->cols=5;m->col_size=65;return 0;
    }
    struct amdxdna_drm_query_aie_status *s=(void*)a->buffer;
    if(s->buffer_size!=325)return -1;
    s->cols_filled=2;((unsigned char*)s->buffer)[324]=0xab;return 0;
}
int main(void){metadata();capture("test");return 0;}
