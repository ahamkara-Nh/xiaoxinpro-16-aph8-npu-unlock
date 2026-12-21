#!/bin/bash
set -eu
cd "$(dirname "$0")/../../../build/v14"
inc=../v12/usr/include/efi
lib=../v12/usr/lib
gcc -I$inc -I$inc/x86_64 -fpic -ffreestanding -fno-stack-protector -fshort-wchar -mno-red-zone -DGNU_EFI_USE_MS_ABI -fno-strict-aliasing -fno-builtin -Wall -Wextra -Werror -Os -c ../../solution/windows/efi-enabler/main.c -o main.o
ld -nostdlib -znocombreloc -T $lib/elf_x86_64_efi.lds -shared -Bsymbolic --no-undefined $lib/crt0-efi-x86_64.o main.o -L$lib -lefi -lgnuefi -o npu.so
objcopy -j .text -j .sdata -j .data -j .dynamic -j .dynsym -j .rel -j .rela -j .reloc --target=efi-app-x86_64 npu.so NPU14.EFI
objdump -p NPU14.EFI | grep -E 'Subsystem|AddressOfEntry|Relocation Directory'
