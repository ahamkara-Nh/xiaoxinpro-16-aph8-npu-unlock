#include <efi.h>
#include <efilib.h>
#include <efipciio.h>
#include <libsmbios.h>

static EFI_GUID esp={0x68a790f2,0x4b26,0x4e7a,{0xb3,0x62,0x62,0x16,0xdc,0x1a,0x5f,0xa9}};
static EFI_GUID fs=EFI_SIMPLE_FILE_SYSTEM_PROTOCOL_GUID, rb=EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL_GUID;
static EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL *io;
static EFI_FILE_HANDLE logf;
static int good=1;

static void note(CHAR16 *fmt,...) {
    CHAR16 w[200];
    CHAR8 b[200];
    va_list ap;
    va_start(ap,fmt);
    VSPrint(w,sizeof w,fmt,ap);
    va_end(ap);
    UINTN n=StrLen(w), size=n;
    for(UINTN i=0;i<n;i++) b[i]=(CHAR8)w[i];
    static UINTN used=0;
    used+=n;
    if(used>8192 || !logf || logf->Write(logf,&size,b)!=EFI_SUCCESS || size!=n) good=0;
}
static int checkpoint(void) {
    note(L"Preflight passed. Beginning v117 sequence.\r\n");
    return good && logf->Flush(logf)==EFI_SUCCESS;
}
static int pci(UINT32 a,UINT32 *v) {
    *v=~0u;
    EFI_STATUS s=io->Pci.Read(io,EfiPciIoWidthUint32,a,1,v);
    note(L"PCI %08x %08x %r\r\n",a,*v,s);
    return !s && good;
}
static int cfg(UINT32 a,UINT32 *v,int write) {
    return !(write?io->Pci.Write:io->Pci.Read)(io,EfiPciIoWidthUint32,a,1,v);
}
/* Preserve the SMN selector. No file or console calls inside the transaction. */
static int smn(UINT32 a,UINT32 expected,UINT32 value,int write) {
    UINT32 saved,echo,v=~0u;
    EFI_TPL tpl=BS->RaiseTPL(TPL_NOTIFY);
    int ok=cfg(0x60,&saved,0);
    if(ok) {
        ok=cfg(0x60,&a,1) && cfg(0x60,&echo,0) && echo==a &&
           cfg(0x64,&v,0) && v==expected;
        if(ok && write) ok=cfg(0x60,&echo,0) && echo==a && cfg(0x64,&value,1);
        if(!cfg(0x60,&saved,1)) ok=0;
    }
    BS->RestoreTPL(tpl);
    note(L"SMN %08x read=%08x expected=%08x write=%d target=%08x ok=%d\r\n",a,v,expected,write,value,ok);
    return ok && good;
}
static int check(UINT32 a,UINT32 v) { return smn(a,v,0,0); }
static int change(UINT32 a,UINT32 old,UINT32 v) { return smn(a,old,v,1); }
#include "../v12/sequence.h"

static int machine(void) {
    EFI_GUID g=SMBIOS3_TABLE_GUID;
    SMBIOS3_STRUCTURE_TABLE *t;
    UINT8 *p,*end;
    if(!LibGetSystemConfigurationTable(&g,(VOID**)&t) && t) {
        if(!t->TableAddress || t->TableMaximumSize>0x1000000) return 0;
        p=(UINT8*)t->TableAddress;
        end=p+t->TableMaximumSize;
    } else {
        EFI_GUID g2=SMBIOS_TABLE_GUID;
        SMBIOS_STRUCTURE_TABLE *t2;
        if(LibGetSystemConfigurationTable(&g2,(VOID**)&t2) || !t2 || !t2->TableAddress) return 0;
        p=(UINT8*)(UINTN)t2->TableAddress;
        end=p+t2->TableLength;
    }
    int seen=0;
    while(end-p>=6 && p[0]!=127) {
        if(p[1]<4 || p[1]>end-p-2) return 0;
        UINT8 *q=p+p[1];
        unsigned idx=1;
        while(q+1<end && *q) {
            UINT8 *start=q;
            while(q<end && *q) q++;
            if(q==end) return 0;
            if(p[0]<=1 && p[1]>=6 && p[5]==idx) {
                if(!p[0] && q-start==8 && !CompareMem(start,"MDCN39WW",8)) seen|=1;
                if(p[0]==1 && q-start==4 && !CompareMem(start,"83AR",4)) seen|=2;
            }
            idx++;
            if(q+1>=end) return 0;
            if(!q[1]) break;
            q++;
        }
        if(seen==3) return 1;
        if(q+1>=end || q[0] || q[1]) return 0;
        p=q+2;
    }
    return 0;
}
static EFI_HANDLE partition(EFI_GUID *id) {
    EFI_HANDLE *h,match=NULL;
    UINTN n;
    if(BS->LocateHandleBuffer(ByProtocol,&fs,NULL,&n,&h)) return NULL;
    for(UINTN i=0;i<n;i++) {
        EFI_DEVICE_PATH *p=DevicePathFromHandle(h[i]);
        while(p && !IsDevicePathEnd(p) && DevicePathNodeLength(p)>=4) {
            UINT8 *d=(UINT8*)p;
            if(d[0]==MEDIA_DEVICE_PATH && d[1]==MEDIA_HARDDRIVE_DP &&
               DevicePathNodeLength(p)==42 && d[41]==2 && !CompareMem(d+24,id,16) &&
               IsDevicePathEnd(NextDevicePathNode(p))) {
                if(match) { FreePool(h); return NULL; }
                match=h[i];
                break;
            }
            p=NextDevicePathNode(p);
        }
    }
    FreePool(h);
    return match;
}
static int bridge(void) {
    EFI_HANDLE *h;
    UINTN n,count=0;
    if(BS->LocateHandleBuffer(ByProtocol,&rb,NULL,&n,&h)) return 0;
    for(UINTN i=0;i<n;i++) {
        EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL *r;
        UINT32 id;
        if(!BS->HandleProtocol(h[i],&rb,(VOID**)&r) && !r->SegmentNumber &&
           !r->Pci.Read(r,EfiPciIoWidthUint32,0,1,&id) && id==0x14e81022) {
            io=r;
            count++;
        }
    }
    FreePool(h);
    note(L"Matching root bridges: %d\r\n",count);
    return count==1;
}
EFI_STATUS efi_main(EFI_HANDLE image,EFI_SYSTEM_TABLE *st) {
    InitializeLib(image,st);
    Print(L"NPU v14 / Lenovo 83AR / NVMe\r\n");
    EFI_HANDLE w=partition(&esp),win=NULL;
    EFI_FILE_HANDLE root=w?LibOpenRoot(w):NULL;
    if(!root || root->Open(root,&logf,L"\\EFI\\NPU14\\NPU14.LOG",EFI_FILE_MODE_READ|EFI_FILE_MODE_WRITE,0)) {
        Print(L"NPU14 log unavailable. No changes.\r\n");
        BS->Stall(5000000);
        return EFI_NOT_FOUND;
    }
    root->Close(root);
    // Reuse a fixed file, never append boot history to the ESP.
    static CHAR8 blank[8192];
    SetMem(blank,sizeof blank,' ');
    UINTN size=sizeof blank;
    if(logf->Write(logf,&size,blank) || size!=sizeof blank || logf->SetPosition(logf,0)) good=0;
    EFI_TIME time={0};
    RT->GetTime(&time,NULL);
    note(L"\r\nNPU v14 %04d-%02d-%02d %02d:%02d:%02d\r\n",time.Year,time.Month,time.Day,time.Hour,time.Minute,time.Second);
    EFI_DEVICE_PATH *path=w?FileDevicePath(w,L"\\EFI\\Microsoft\\Boot\\bootmgfw.efi"):NULL;
    EFI_STATUS s=path?BS->LoadImage(FALSE,image,path,NULL,0,&win):EFI_NOT_FOUND;
    note(L"Windows LoadImage: %r\r\n",s);
    if(s) {
        logf->Close(logf);
        Print(L"Windows LoadImage: %r. No changes.\r\n",s);
        BS->Stall(5000000);
        return s;
    }
    int model=machine();
    note(L"83AR MDCN39WW: %d\r\n",model);
    CHAR16 *result=L"SKIP - preflight failed";
    int partial=0;
    if(model && bridge() && probe()) {
        partial=!enable();
        result=!partial?L"PASS - PCI 1022:1502 visible":L"STOP - enable failed, possible partial changes";
    }
    note(L"%s\r\n",result);
    if(logf->Flush(logf) || !good) Print(L"Log incomplete\r\n");
    logf->Close(logf);
    if(partial) {
        Print(L"%s\r\nPower off. Select Windows Boot Manager via F12.\r\n",result);
        BS->Stall(10000000);
        BS->UnloadImage(win);
        return EFI_ABORTED;
    }
    Print(L"%s\r\nStarting Windows...\r\n",result);
    BS->Stall(3000000);
    s=BS->StartImage(win,NULL,NULL);
    Print(L"Windows returned %r\r\n",s);
    BS->Stall(5000000);
    return s;
}
