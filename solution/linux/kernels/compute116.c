// Phoenix XDNA1: one MLIR-AIE column, 4 compute rows. No CPU execution fallback.
#include <stdio.h>
#include <emmintrin.h>
#include <stdlib.h>
#include <stdint.h>
#include <unistd.h>
#include <fcntl.h>
#include <string.h>
#include <time.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#define __counted_by(x)
#include "upstream.h"
enum { N=4096, HEAP=64<<20 };
typedef struct { uint32_t h; uint64_t addr; void *p; size_t len; } BO;
static BO heap;
static int fd;
static void die(const char *msg){perror(msg);exit(2);}
#define CALL(op,a) do{if(ioctl(fd,DRM_IOCTL_AMDXDNA_##op,&(a))<0)die(#op);}while(0)
// Replace only a subrange of our own reservation, as in AMD's KMQ shim.
static void *map_heap(int device,off_t offset){
    char *base=mmap(NULL,2*HEAP,PROT_NONE,MAP_PRIVATE|MAP_ANONYMOUS|MAP_32BIT,-1,0);
    if(base==MAP_FAILED)die("reserve heap");
    size_t lead=(-(uintptr_t)base)&(HEAP-1);
    char *aligned=base+lead;
    void *result=mmap(aligned,HEAP,PROT_READ|PROT_WRITE,MAP_SHARED|MAP_FIXED,device,offset);
    if(result==MAP_FAILED)die("map heap");
    if(result!=aligned || (uintptr_t)result%HEAP || (uintptr_t)result+HEAP > (1ULL<<31)){puts("heap alignment failed");exit(2);}
    if(lead && munmap(base,lead))die("release prefix");
    if(munmap(aligned+HEAP,HEAP-lead))die("release suffix");
    return result;
}
static struct amdxdna_drm_query_aie_metadata meta;
static int query(unsigned param,void *p,unsigned size){
    struct amdxdna_drm_get_info info={.param=param,.buffer_size=size,.buffer=(uintptr_t)p};
    return ioctl(fd,DRM_IOCTL_AMDXDNA_GET_INFO,&info);
}
static void metadata(void){
    if(query(DRM_AMDXDNA_QUERY_AIE_METADATA,&meta,sizeof(meta))<0){
        perror("AIE_METADATA");meta.cols=0;return;
    }
    printf("AIE %u.%u cols=%u rows=%u bytes/column=%u\n",meta.version.major,meta.version.minor,meta.cols,meta.rows,meta.col_size);
    const struct amdxdna_drm_query_aie_tile_metadata tiles[]={meta.core,meta.mem,meta.shim};
    for(int j=0;j<3;j++)
        printf("tile=%s rows=%u start=%u DMA=%u locks=%u events=%u\n",
            (const char*[]){"core","mem","shim"}[j],tiles[j].row_count,tiles[j].row_start,
            tiles[j].dma_channel_count,tiles[j].lock_count,tiles[j].event_reg_count);
}
static void capture(const char *phase){
    static unsigned char raw[65536];
    size_t n=(size_t)meta.cols*meta.col_size;
    if(!n || n>sizeof raw){puts("No supported AIE status size");return;}
    memset(raw,0,n);
    struct amdxdna_drm_query_aie_status status={.buffer=(uintptr_t)raw,.buffer_size=n};
    printf("AIE query %s\n",phase);
    if(query(DRM_AMDXDNA_QUERY_AIE_STATUS,&status,sizeof status)<0){
        perror("AIE_STATUS");return;
    }
    printf("AIE %s mask=%#x bytes=%zu\n",phase,status.cols_filled,n);
    for(size_t i=0;i<n;i+=32){
        size_t end=i+32<n?i+32:n, j=i;
        while(j<end && !raw[j])j++;
        if(j==end)continue;
        printf("AIE %s %04zx ",phase,i);
        for(j=i;j<end;j++)printf("%02x",raw[j]);
        putchar('\n');
    }
    printf("AIE end %s\n",phase);
}
static BO create(unsigned type,size_t size){
    struct amdxdna_drm_create_bo b={.size=size,.type=type};
    printf("allocate type=%u size=%zu\n",type,size);
    CALL(CREATE_BO,b);
    struct amdxdna_drm_get_bo_info i={.handle=b.handle};
    CALL(GET_BO_INFO,i);
    void *p;
    if(type==AMDXDNA_BO_DEV){
        uint64_t off=i.xdna_addr-heap.addr;
        if(!heap.p || size>HEAP || off>HEAP-size){puts("bad heap offset");exit(2);}
        p=(char*)heap.p+off;
    }else{
        if(type==AMDXDNA_BO_DEV_HEAP){
            if(size!=HEAP)exit(2);
            p=map_heap(fd,i.map_offset);
            printf("heap=%p alignment=64MiB verified\n",p);
        }else {
            // Request low userspace mappings only for shared data, never truncate a DMA address.
            int flags=MAP_SHARED | (type==AMDXDNA_BO_SHARE ? MAP_32BIT : 0);
            p=mmap(NULL,size,PROT_READ|PROT_WRITE,flags,fd,i.map_offset);
        }
        if(p==MAP_FAILED)die("mmap");
        i=(struct amdxdna_drm_get_bo_info){.handle=b.handle};
        CALL(GET_BO_INFO,i);
    }
    if(i.xdna_addr==AMDXDNA_INVALID_ADDR)i.xdna_addr=(uintptr_t)p;
    printf("bo=%u mapped=%p xdna=%#llx\n",b.handle,p,i.xdna_addr);
    return (BO){b.handle,i.xdna_addr,p,size};
}
// x86 cache maintenance on mapped, cache-line-aligned BOs (AMD XDNA shim).
static void flush(BO b,unsigned dir){
    (void)dir;
    long line=sysconf(_SC_LEVEL1_DCACHE_LINESIZE);
    if(line!=64 || !b.p || ((uintptr_t)b.p%64)){
        puts("Unexpected cache alignment");exit(2);
    }
    _mm_mfence();
    for(size_t offset=0;offset<b.len;offset+=64)
        _mm_clflush((const char *)b.p+offset);
    _mm_mfence();
}
static int input(int,int);
static void diagnostic(BO c,int plus,int r,int factor){
    flush(c,1);
    unsigned changed=0,correct=0;
    for(int j=0;j<(plus?64:N);j++){
        int got=plus?((int32_t*)c.p)[j]:((int16_t*)c.p)[j];
        changed+=got!=(plus?0x55555555:0x5555);
        correct+=got==(plus?j+2:input(j,r)*factor);
        if(j<4)printf("sample[%d]=%d\n",j,got);
    }
    printf("DIAGNOSTIC ONLY changed=%u matching=%u\n",changed,correct);
}
static BO load(const char *path,size_t size){
    FILE *f=fopen(path,"rb");if(!f)die(path);
    BO b=create(AMDXDNA_BO_DEV,size);
    if(fread(b.p,1,size,f)!=size || fgetc(f)!=EOF){puts("artifact length mismatch");exit(2);}
    fclose(f);flush(b,0);return b;
}
static int check_plus(const int32_t *y){
    int bad=0;
    for(int i=0;i<64;i++)
        if(y[i]!=i+2 && ++bad<=3)printf("plus[%d]=%d expected=%d\n",i,y[i],i+2);
    printf("add matches=%d/64 first=%d last=%d\n",64-bad,y[0],y[63]);
    return bad;
}
static int input(int i,int r){return ((i*73+17*r+11)%997)-498;}
static int verify(const int16_t *out,int r,int factor){
    int errors=0;
    for(int i=0;i<N;i++){
        int ref=input(i,r)*factor;
        if(out[i]!=ref && ++errors<=3)printf("mismatch index=%d got=%d expected=%d\n",i,out[i],ref);
    }
    printf("round=%d factor=%d matches=%d/%d first=%d last=%d\n",r,factor,N-errors,N,out[0],out[N-1]);
    return errors;
}
static void put64(uint32_t *p,uint64_t v){memcpy(p,&v,8);}
int main(int argc,char **argv){
    setbuf(stdout,NULL);
    if(argc==2 && !strcmp(argv[1],"--selftest")){
        fd=-1;metadata();if(meta.cols)return 1;
        int zero=open("/dev/zero",O_RDWR);
        if(zero<0)die("open zero");
        for(int j=0;j<16;j++){
            volatile unsigned char *p=map_heap(zero,0);
            p[0]=23;p[HEAP-1]=45;
            if(p[0]!=23 || p[HEAP-1]!=45 || munmap((void*)p,HEAP))return 1;
        }
        close(zero);
        puts("low aligned mapping selftest passed");
        _Alignas(64) int32_t sample[64];
        BO check={.p=sample,.len=sizeof sample};
        memset(sample,0x55,sizeof sample);diagnostic(check,1,1,3);
        for(int i=0;i<64;i++)sample[i]=i+2;
        diagnostic(check,1,1,3);
        if(check_plus(sample))return 1;
        int16_t y[N];for(int i=0;i<N;i++)y[i]=input(i,1)*3;
        if(verify(y,1,3))return 1;
        y[511]++;if(verify(y,1,3)!=1)return 1;
        int32_t z[64];for(int i=0;i<64;i++)z[i]=i+2;
        if(check_plus(z))return 1;
        z[5]=0;return check_plus(z)!=1;
    }
    int empty=argc==2 && !strcmp(argv[1],"--empty");
    int plus=empty || (argc==2 && !strcmp(argv[1],"--plus"));
    if(argc!=1 && !plus)return 5;
    puts(empty?"TEST empty transaction":plus?"TEST add_one":"TEST vector_scalar_mul");
    puts("v11.6 AIE snapshots");
    alarm(22);
    fd=open("/dev/accel/accel0",O_RDWR|O_CLOEXEC);if(fd<0)die("open accel0");
    heap=create(AMDXDNA_BO_DEV_HEAP,HEAP);
    struct amdxdna_qos_info qos={.priority=AMDXDNA_QOS_NORMAL_PRIORITY};
    struct amdxdna_drm_create_hwctx ctx={.qos_p=(uintptr_t)&qos,.max_opc=2048,.num_tiles=4};
    CALL(CREATE_HWCTX,ctx);
    printf("context=%u syncobj=%u\n",ctx.handle,ctx.syncobj_handle);
    BO pdi=plus?load("/plus.pdi",2624):load("/main.pdi",2288);
    struct {uint16_t count,pad[3];struct amdxdna_cu_config cu;} cfg={.count=1,.cu={.cu_bo=pdi.h,.cu_func=0}};
    struct amdxdna_drm_config_hwctx config={.handle=ctx.handle,.param_type=DRM_AMDXDNA_HWCTX_CONFIG_CU,
        .param_val=(uintptr_t)&cfg,.param_val_size=sizeof cfg};
    CALL(CONFIG_HWCTX,config);
    puts("PDI configured");
    if(plus){metadata();capture("configured");}
    BO inst=empty?load("/empty.bin",16):plus?load("/plus.bin",328):load("/inst.bin",420),a=create(AMDXDNA_BO_SHARE,N*2),c=create(AMDXDNA_BO_SHARE,N*2),
       f=create(AMDXDNA_BO_SHARE,4096),cmd=create(AMDXDNA_BO_CMD,4096);
    uint32_t handles[]={inst.h,a.h,c.h,f.h};
    printf("instruction bytes=%zu heap offset=%llu\n",inst.len,(unsigned long long)(inst.addr-heap.addr));
    for(int r=1;r<=(plus?1:2);r++){
        int factor=r==1?3:7;
        for(int i=0;i<N;i++)((int16_t*)a.p)[i]=input(i,r);
        *(int32_t*)f.p=factor; memset(c.p,0x55,c.len);
        if(plus){
            memset(a.p,0,a.len);memset(f.p,0,f.len);
            for(int i=0;i<64;i++)((int32_t*)a.p)[i]=i+1;
        }
        flush(a,0);flush(f,0);flush(c,0);
        // ERT_START_CU, one CU mask and 15 argument words (kernels_main.json).
        uint32_t *w=cmd.p;memset(w,0,cmd.len);
        w[0]=1u|(16u<<12)|(3u<<28);w[1]=1;
        put64(w+2,3);put64(w+4,inst.addr);w[6]=inst.len/4;
        put64(w+7,a.addr);put64(w+9,plus?f.addr:c.addr);put64(w+11,plus?c.addr:f.addr);
        struct amdxdna_drm_exec_cmd e={.hwctx=ctx.handle,.cmd_handles=cmd.h,.cmd_count=1,
            .args=(uintptr_t)handles,.arg_count=4};
        CALL(EXEC_CMD,e);
        printf("submitted seq=%llu\n",e.seq);
        if(plus){
            usleep(150000);
            capture("after150ms");
        }
        struct timespec now;clock_gettime(CLOCK_MONOTONIC,&now);
        struct drm_syncobj_timeline_wait wait={.handles=(uintptr_t)&ctx.syncobj_handle,
            .points=(uintptr_t)&e.seq,.count_handles=1,.timeout_nsec=(now.tv_sec+10)*1000000000LL+now.tv_nsec};
        if(ioctl(fd,DRM_IOCTL_SYNCOBJ_TIMELINE_WAIT,&wait)<0)die("wait fence");
        printf("ERT state=%u\n",w[0]&15);
        if((w[0]&15)!=4){
            // A signalled fence can represent driver recovery. Never count that as success.
            if(!empty)diagnostic(c,plus,r,factor);
            return 3;
        }
        if(empty)break;
        flush(c,1);
        if(plus?check_plus(c.p):verify(c.p,r,factor))return 4;
    }
    struct amdxdna_drm_destroy_hwctx d={.handle=ctx.handle};
    CALL(DESTROY_HWCTX,d);close(fd);
    puts(empty?"EMPTY_COMMAND_COMPLETE":plus?"NPU_ADD_PASS 64/64":"NPU_COMPUTE_PASS 8192/8192");
    return 0;
}
