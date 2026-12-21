import build_initrd as b
from pathlib import Path
import sys
original=b.build_cpio
def add_probe(entries,script):
    helper=Path('build/pci-v8').read_bytes()
    assert helper[:6]==b'\x7fELF\x02\x01'
    assert not any(e['name']=='pci-v8' for e in entries)
    entries.append(dict(name='pci-v8',mode=0o100755,uid=0,gid=0,nlink=1,mtime=0,data=helper))
    archive=original(entries,script)
    assert archive.count(helper)==1 and archive.count(Path(script).read_bytes())==1
    return archive
b.build_cpio=add_probe
sys.argv=['build_v101','--script','research/experiments/npuinit-iterations/npuinit-v101','--cpio','build/v101.cpio','--out','build/v101.img']
b.main()
