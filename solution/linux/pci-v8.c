/* Linux x86-64, fixed PCI mechanism #1 reads only. Never write CFC. */
#include <sys/io.h>
#include <stdio.h>
#include <stdint.h>
static uint32_t readcfg(unsigned bus,unsigned fn,unsigned off){
    unsigned addr=0x80000000u|(bus<<16)|(fn<<8)|off;
    outl(addr,0xcf8);
    return inl(0xcfc);
}
int main(void){
    if(ioperm(0xcf8,8,1)){perror("PCI ioperm");return 2;}
    unsigned saved=inl(0xcf8);
    int ok=1;
    for(int pass=1;pass<=3;pass++){
        unsigned a=readcfg(0x64,5,0),b=readcfg(0x65,0,0);
        unsigned h=readcfg(0x65,0,12),id=readcfg(0x65,1,0);
        unsigned c=readcfg(0x66,3,0);
        outl(saved,0xcf8);
        int valid=a==0x15e21022 && b==0x14ec1022 && c==0x15c01022;
        printf("pass=%d 64:00.5=%08x 65:00.0=%08x header=%02x MF=%u 65:00.1=%08x 66:00.3=%08x controls=%s\n",
            pass,a,b,(h>>16)&255,(h>>23)&1,id,c,valid?"OK":"INVALID");
        ok &= valid;
    }
    return ok?0:1;
}
