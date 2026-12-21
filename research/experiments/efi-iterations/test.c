#include <assert.h>
#include <stdio.h>
static unsigned step,fail,writes;
static int ok(void){return ++step!=fail;}
static int pci(unsigned a,unsigned *v);
static int change(unsigned a,unsigned b,unsigned c);
static int check(unsigned a,unsigned v);
static int checkpoint(void){return ok();}
#include "sequence.h"
static int pci(unsigned a,unsigned *v) {
    switch(a) {
    case 0:*v=0x14e81022;break;
    case BR:*v=0x14eb1022;break;
    case BR+0x18:*v=0x656500;break;
    case BR+0x20:case BR+0x24:*v=0xfff0;break;
    case F0:*v=0x14ec1022;break;
    case F0+12:*v=writes==5?0x800000:0;break;
    case F1:*v=writes==5?0x15021022:~0u;break;
    case 0x90:*v=0x60000000;break;
    default:assert(0);
    }
    if(!ok()) *v=~*v;
    return 1;
}
static const unsigned pairs[][2]={
 {0x18e00210,0x60000000},{0x18e00220,8},{0x18e0021c,0xa0000001},
 {0x10135200,0x10001502},{0x1013a008,0x0079037f}};
static unsigned before(unsigned i){return i<3?0:i==3?0x1502:0x79017f;}
static int change(unsigned a,unsigned b,unsigned c){
    assert(writes<5 && pairs[writes][0]==a && before(writes)==b && pairs[writes][1]==c);
    if(!ok()) return 0;
    writes++;
    return 1;
}
static int check(unsigned a,unsigned v){
    for(unsigned i=0;i<5;i++) if(pairs[i][0]==a){
        assert(v==(i<writes?pairs[i][1]:before(i)));
        return ok();
    }
    assert((a==0x5d978 && v==0xa0e0a324)||(a==0x13b10064 && v==0xa0000001)||
           (a==0x13b10068 && v==8)||((a==0x13b10138||a==0x18e0022c)&&!v));
    return ok();
}
int main(void){
    assert(probe());
    unsigned pre=step;
    assert(enable() && writes==5);
    unsigned total=step;
    for(fail=1;fail<=total;fail++){
        step=writes=0;
        int result=probe() && enable();
        if(fail==pre-2||fail==pre-1) {assert(result);continue;} // informational bridge windows
        assert(!result && step==fail);
        if(fail<=pre) assert(!writes);
    }
    printf("PASS: baseline + %u injected faults + 2 variable bridge windows\n",total-2);
}
