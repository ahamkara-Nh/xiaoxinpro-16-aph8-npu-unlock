/* Only the 83AR configuration recorded in analysis/v117_final.txt. */
#define BR 0x00080200u
#define F0 0x65000000u
#define F1 0x65000100u
static const struct change { unsigned reg, before, after; } plan[] = {
    {0x18e00210, 0, 0x60000000},
    {0x18e00220, 0, 8},
    {0x18e0021c, 0, 0xa0000001},
    {0x10135200, 0x1502, 0x10001502},
    {0x1013a008, 0x0079017f, 0x0079037f}
};
static int probe(void) {
    unsigned v;
    if (!pci(0,&v) || v!=0x14e81022 || !pci(BR,&v) || v!=0x14eb1022 ||
        !pci(BR+0x18,&v) || ((v>>8)&255)!=0x65 || ((v>>16)&255)<0x65 ||
        !pci(F0,&v) || v!=0x14ec1022 || !pci(F0+12,&v) || ((v>>16)&255) ||
        !pci(F1,&v) || v!=0xffffffff || !pci(0x90,&v) || v!=plan[0].after ||
        !check(0x0005d978,0xa0e0a324) || !check(0x13b10064,plan[2].after) ||
        !check(0x13b10068,plan[1].after) || !check(0x13b10138,0) ||
        !check(0x18e0022c,0)) return 0;
    for(unsigned i=0;i<5;i++) if(!check(plan[i].reg,plan[i].before)) return 0;
    return pci(BR+0x20,&v) && pci(BR+0x24,&v) && checkpoint();
}
static int enable(void) {
    for(unsigned i=0;i<5;i++) {
        const struct change *c=&plan[i];
        if(!change(c->reg,c->before,c->after) || !check(c->reg,c->after)) return 0;
    }
    unsigned v;
    if(!pci(F1,&v) || v!=0x15021022 || !pci(F0+12,&v) || ((v>>16)&255)!=128) return 0;
    for(unsigned i=0;i<5;i++) if(!check(plan[i].reg,plan[i].after)) return 0;
    return 1;
}
