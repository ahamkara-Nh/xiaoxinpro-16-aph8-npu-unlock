import build_initrd as b
from pathlib import Path
import sys
original=b.build_cpio
def add_probe(entries,script):
    helper=Path('build/pci-v8').read_bytes()
    assert helper[:6]==b'\x7fELF\x02\x01'
    assert not any(e['name']=='pci-v8' for e in entries)
    entries.append(dict(name='pci-v8',mode=0o100755,uid=0,gid=0,nlink=1,mtime=0,data=helper))
    for name in ('compute','main.pdi','inst.bin','plus.pdi','plus.bin','empty.bin'):
        file=Path('build/v11/compute115') if name=='compute' else Path('solution/linux/kernels')/name
        assert not any(e['name']==name for e in entries)
        entries.append(dict(name=name,mode=0o100755 if name=='compute' else 0o100644,
                            uid=0,gid=0,nlink=1,mtime=0,data=file.read_bytes()))
    archive=original(entries,script)
    for entry in entries[-6:]:
        assert archive.count(entry['data'])==1
    assert archive.count(helper)==1 and archive.count(Path(script).read_bytes())==1
    return archive
b.build_cpio=add_probe
sys.argv=['build_v11','--script','research/experiments/npuinit-iterations/npuinit-v115','--cpio','build/v115.cpio','--out','build/v115.img']
b.main()
