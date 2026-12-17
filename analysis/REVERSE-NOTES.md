# Реверс NbioDisableEnableNbifDevice — полная раскладка (Lenovo MDCN)

## База адресов
PE32 flat-loaded, K = VA - fileoff = 0x9c43280 (кросс-корреляция 1207/1579 ссылок).

## Функция disable/enable @fileoff 0x75ab (= openSIL MpioInitPhx.c:280+)
Аргументы: ecx=GnbHandle, dl=DeviceType.
- Таблица devtype @0x9c5c2a4 (3 байта/entry): devtype,T1,T2; bit=T2+T1*8;
  strap = 0x10134000 + (2*fun)<<8 + dev<<12 — для IPU(devtype9): bit9, strap 0x10135200.
- Write1: intline 0x1013a008 — В LENOVO-БИНАРИНКЕ NO-OP!
  (xor eax,eax; shl eax,cl; not eax => andMask=0xffffffff — значение пишется без изменений;
  вероятно баг исходника/компилятора в Lenovo-ветке). Бит9 intline реально никогда не меняется.
- Write2: strap0 bit28 clear (andMask=0xefffffff) — ЕДИНСТВЕННАЯ реальная запись для IPU.
- Блоки для fun0 (GFX) пропускаются при T2!=0 — для IPU не выполняются.

## RMW helper @0xdb59
(val & [rbp+8]) | [rbp+0xc]; [rbp+8]=последний push перед call (andMask), затем orMask.

## Caller @0x4c00-0x4c6e (Lenovo MDCN39WW)
- devtype6 disable — условный (PCD token 0x1d9, jne skip)
- fuse 0x5d978 читается ТОЛЬКО для отладочного лога
- **call disable(9) @0x4c6a — БЕЗУСЛОВНЫЙ** — Lenovo выключает IPU всегда,
  независимо от фьюзов/PCD. Патч = NOP 5 байт по fileoff 0x4c6a.

## NbifFunctionIPU checker @0x33c1
Читает 0x5d978, тестирует 0x100000 (bit20): set=>"FALSE"(нет кремния), clear=>"TRUE".
У нас bit20=0 — кремний жив, подтверждено и силикон-логикой и логами.

## openSIL подтверждения
- MpioInitPhx.c — enable/disable параметризованы EnableOrDisable; для fun!=0 только 2 записи.
- Комментарий: "no support for re enabling fn0 after disabling" — пере-включение
  не предусмотрено дизайном (намёк на boot-time природу straps).
- NbioBaseInitPhx.c: NBIO_ENABLE_FLR_TBL — FLR для IPU конфигурируется в NBIO init.
- FchUsb: USB4/USB3 отключаются тем же механизмом bit28 (0x10134600 и т.д.)

## Эксперимент v3 (уже проведён)
bit28+bit9 взвелись идеально, readback exact, после rescan держатся.
NPU НЕ появился => либо decode не-live (защёлка), либо power-gating SMU.
v4 — решающий тест на жертве (ACP/audio): hide+show в runtime.
