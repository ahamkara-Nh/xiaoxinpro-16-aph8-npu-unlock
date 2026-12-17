# -*- coding: utf-8 -*-
"""
gpt_expand.py — после raw-записи гибридного GPT-ISO на большую флешку:
расширяет GPT до физического размера диска (аналог `sgdisk -e`),
чтобы в хвосте можно было создать раздел штатными средствами Windows.

Действия:
  1. читает main GPT header (LBA1) и массив записей (LBA2..)
  2. AlternateLBA -> последний сектор физического диска
  3. LastUsableLBA -> физконец - 34
  4. пересчитывает CRC массива записей и заголовков
  5. пишет backup header+entries в конец диска, обновлённый main в начало
"""
import ctypes, ctypes.wintypes as w, sys, struct, binascii

GENERIC_READ  = 0x80000000
GENERIC_WRITE = 0x40000000
FILE_SHARE_READ  = 1
FILE_SHARE_WRITE = 2
OPEN_EXISTING = 3
FILE_BEGIN = 0

kernel32 = ctypes.WinDLL('kernel32', use_last_error=True)
kernel32.CreateFileW.restype = w.HANDLE
kernel32.CreateFileW.argtypes = [w.LPCWSTR, w.DWORD, w.DWORD, w.LPVOID, w.DWORD, w.DWORD, w.HANDLE]
kernel32.ReadFile.restype = w.BOOL
kernel32.ReadFile.argtypes = [w.HANDLE, w.LPVOID, w.DWORD, ctypes.POINTER(w.DWORD), w.LPVOID]
kernel32.WriteFile.restype = w.BOOL
kernel32.WriteFile.argtypes = [w.HANDLE, w.LPCVOID, w.DWORD, ctypes.POINTER(w.DWORD), w.LPVOID]
kernel32.CloseHandle.argtypes = [w.HANDLE]
kernel32.SetFilePointerEx.restype = w.BOOL
kernel32.SetFilePointerEx.argtypes = [w.HANDLE, ctypes.c_int64, ctypes.POINTER(ctypes.c_int64), w.DWORD]

INVALID = w.HANDLE(-1).value

def fail(m):
    print("FATAL:", m); sys.exit(1)

def open_disk(num):
    h = kernel32.CreateFileW(chr(92)*2 + "." + chr(92) + "PhysicalDrive" + str(num), GENERIC_READ|GENERIC_WRITE,
                             FILE_SHARE_READ|FILE_SHARE_WRITE, None, OPEN_EXISTING, 0x80, None)
    if not h or h == INVALID:
        fail(f"open drive err={ctypes.get_last_error()}")
    return h

def seek(h, off):
    newpos = ctypes.c_int64(0)
    if not kernel32.SetFilePointerEx(h, off, ctypes.byref(newpos), FILE_BEGIN):
        fail(f"seek err={ctypes.get_last_error()}")

def read(h, n):
    buf = ctypes.create_string_buffer(n)
    br = w.DWORD(0)
    if not kernel32.ReadFile(h, buf, n, ctypes.byref(br), None) or br.value != n:
        fail(f"read err={ctypes.get_last_error()}")
    return buf.raw

def write(h, data):
    bw = w.DWORD(0)
    if not kernel32.WriteFile(h, data, len(data), ctypes.byref(bw), None) or bw.value != len(data):
        fail(f"write err={ctypes.get_last_error()}")

def disk_size_bytes(h):
    # IOCTL_DISK_GET_LENGTH_INFO = 0x0007405C
    out = ctypes.create_string_buffer(8)
    ret = w.DWORD(0)
    if not kernel32.DeviceIoControl(h, 0x0007405C, None, 0, out, 8, ctypes.byref(ret), None):
        fail("GET_LENGTH err")
    return struct.unpack('<Q', out.raw)[0]

def parse_header(sec):
    assert sec[:8] == b'EFI PART', "no GPT signature"
    (sig, rev, hsize, hcrc, resv, cur_lba, alt_lba, first_usable, last_usable,
     disk_guid, entries_lba, num_entries, ent_size, entries_crc) = struct.unpack('<8sIIIIQQQQ16sQIII', sec[:92])
    return dict(rev=rev, hsize=hsize, cur=cur_lba, alt=alt_lba, firstu=first_usable,
                lastu=last_usable, guid=disk_guid, entlba=entries_lba,
                nument=num_entries, entsz=ent_size, entcrc=entries_crc)

def build_header(h, cur_lba, alt_lba, last_usable, entries_crc):
    hcrc = 0
    raw = struct.pack('<8sIIIIQQQQ16sQIII', b'EFI PART', h['rev'], 92, 0, 0,
                      cur_lba, alt_lba, h['firstu'], last_usable, h['guid'],
                      h['entlba'] if cur_lba == 1 else (alt_lba - 32),
                      h['nument'], h['entsz'], entries_crc)
    crc = binascii.crc32(raw) & 0xffffffff
    raw = struct.pack('<8sIIIIQQQQ16sQIII', b'EFI PART', h['rev'], 92, crc, 0,
                      cur_lba, alt_lba, h['firstu'], last_usable, h['guid'],
                      h['entlba'] if cur_lba == 1 else (alt_lba - 32),
                      h['nument'], h['entsz'], entries_crc)
    return raw + bytes(512 - len(raw))

def main():
    num = int(sys.argv[1])
    h = open_disk(num)
    size = disk_size_bytes(h)
    last_sector = size // 512 - 1
    print(f"disk bytes: {size} ({size/1e9:.1f} GB), last LBA: {last_sector}")

    seek(h, 512)
    sec = read(h, 512)
    hdr = parse_header(sec)
    print(f"GPT: entries at LBA{hdr['entlba']}, count {hdr['nument']}, ent-size {hdr['entsz']}")
    print(f"  current: alt={hdr['alt']} lastUsable={hdr['lastu']}  -> iso end ~{(hdr['lastu']+1)*512/1e9:.2f} GB")

    # прочитать массив записей (обычно 128*128=16KiB, читаем по факту)
    ent_bytes = hdr['nument'] * hdr['entsz']
    seek(h, hdr['entlba'] * 512)
    entries = read(h, ent_bytes)
    entries_crc = binascii.crc32(entries) & 0xffffffff

    new_last_usable = last_sector - 33  # 1 backup hdr + 32 сектора массива записей
    if new_last_usable <= hdr['lastu']:
        print("расширять нечего — usable уже покрывает диск?"); sys.exit(0)

    # main header: cur=1, alt=last_sector
    main_hdr = build_header(hdr, 1, last_sector, new_last_usable, entries_crc)
    # backup header: cur=last_sector, alt=1, entries идут перед ним
    bkp_hdr  = build_header(hdr, last_sector, 1, new_last_usable, entries_crc)
    # для backup entries_lba должно указывать на массив в конце
    bkp_entries_lba = last_sector - 32
    # пересоберём backup с правильным entries_lba
    raw = struct.pack('<8sIIIIQQQQ16sQIII', b'EFI PART', hdr['rev'], 92, 0, 0,
                      last_sector, 1, hdr['firstu'], new_last_usable, hdr['guid'],
                      bkp_entries_lba, hdr['nument'], hdr['entsz'], entries_crc)
    crc = binascii.crc32(raw) & 0xffffffff
    bkp_hdr = struct.pack('<8sIIIIQQQQ16sQIII', b'EFI PART', hdr['rev'], 92, crc, 0,
                          last_sector, 1, hdr['firstu'], new_last_usable, hdr['guid'],
                          bkp_entries_lba, hdr['nument'], hdr['entsz'], entries_crc) + bytes(512-92)

    # пишем: main header (LBA1), backup entries + backup header (в конец)
    seek(h, 512); write(h, main_hdr)
    seek(h, bkp_entries_lba * 512); write(h, entries)
    seek(h, last_sector * 512); write(h, bkp_hdr)
    kernel32.FlushFileBuffers(h)
    # IOCTL_DISK_UPDATE_PROPERTIES — заставить Windows перечитать таблицу разделов
    ret = w.DWORD(0)
    kernel32.DeviceIoControl(h, 0x00070140, None, 0, None, 0, ctypes.byref(ret), None)
    kernel32.CloseHandle(h)
    print(f"OK: GPT expanded, lastUsable {hdr['lastu']} -> {new_last_usable}")
    print(f"  свободно теперь: ~{(new_last_usable-hdr['lastu'])*512/1e9:.1f} GB в хвосте")

if __name__ == '__main__':
    main()
