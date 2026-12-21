import os, json, time, sys
from pathlib import Path
root=Path(__file__).resolve().parents[3]/'build/v13'
os.chdir(root)
capi=Path(sys.prefix)/'Lib/site-packages/onnxruntime/capi'
driver=Path('C:/Windows/System32/DriverStore/FileRepository/kipudrv.inf_amd64_afd7a4bb09c80ac6')
paths=[os.add_dll_directory(str(d)) for d in (capi,driver)]
os.environ['PATH']=os.pathsep.join([str(capi),str(driver),os.environ['PATH']])
os.environ['XLNX_VART_FIRMWARE']=str(root/'1x4.xclbin')
import numpy as np
from PIL import Image
import onnxruntime as rt
print(rt.get_available_providers())
cpu=rt.InferenceSession('face.onnx',providers=['CPUExecutionProvider'])
inp=cpu.get_inputs()[0]
print(inp.name,inp.shape)
def prep(img):
    x=np.array(img.resize((640,640),Image.Resampling.BILINEAR),np.float32)[:,:,::-1]
    return np.ascontiguousarray((x-[104,117,123]).transpose(2,0,1)[None],np.float32)
samples=[prep(Image.open('astronaut.png').convert('RGB')),prep(Image.new('RGB',(640,640)))]
refs=[cpu.run(None,{inp.name:x}) for x in samples]
print('CPU',[(a[1][0,:,1].max(),a[1][0,:,1].argmax()) for a in refs])
so=rt.SessionOptions()
so.intra_op_num_threads=1
so.enable_profiling=True
opts=dict(config_file=str(root/'vaip_config.json'),cacheDir=str(root),cacheKey='cache')
ep='VitisAIExecutionProvider'
s=rt.InferenceSession('face.onnx',sess_options=so,providers=[(ep,opts)])
s.disable_fallback()
print(s.get_providers())
assert ep in s.get_providers()
for i,x in enumerate(samples*2):
    out=s.run(None,{inp.name:x})
    conf=out[1][0,:,1]
    print('sample',i%2,'score',conf.max(),'anchor',conf.argmax(),'MAE', [float(np.mean(abs(a-b))) for a,b in zip(out,refs[i%2])])
    np.savez('result%d.npz'%i,*out)
profile=s.end_profiling()
from collections import Counter
counts=Counter(a['args']['provider'] for a in json.load(open(profile)) if 'provider' in a.get('args',{}))
print(profile,counts)
assert counts[ep]>0
def best_box(loc,conf):
    k=int(conf[0,:,1].argmax())
    for step,sizes in [(8,(16,32)),(16,(64,128)),(32,(256,512))]:
        n=640//step
        if k<2*n*n:
            y,x=divmod(k//2,n)
            size=sizes[k%2]
            break
        k-=2*n*n
    delta=loc[0,conf[0,:,1].argmax()]
    center=(np.array([x,y])+.5)*step+delta[:2]*.1*size
    half=.5*size*np.exp(delta[2:]*.2)
    return np.r_[center-half,center+half]*512/640
runs=[np.load('result%d.npz'%i) for i in range(4)]
for i in range(2):
    assert all(np.array_equal(runs[i][k],runs[i+2][k]) for k in runs[i].files)
    for conf in (runs[i]['arr_1'],refs[i][1]):
        assert bool(conf[0,:,1].max()>.8)==(i==0)
a=best_box(*refs[0][:2])
b=best_box(runs[0]['arr_0'],runs[0]['arr_1'])
inter=np.maximum(0,np.minimum(a[2:],b[2:])-np.maximum(a[:2],b[:2])).prod()
iou=inter/((a[2:]-a[:2]).prod()+(b[2:]-b[:2]).prod()-inter)
print('CPU box',a,'NPU pipeline box',b,'IoU',iou)
assert iou>.9 and counts[ep]>=4
print('PASS: photo, blank, repeatability, CPU agreement, VitisAI profile')
