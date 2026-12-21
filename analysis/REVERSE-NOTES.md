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

## 2026-12-18: SMU feature control + скрытые Lenovo патчи IPU

### SMU feature control (msg 0x05)
- В `AmdNbioPei` есть отправка SMU-сообщения **0x05** с тремя масками
  (`PcdSmuFeatureControlDefines`, `...DefinesExt`, `...Defines64`).
- В Lenovo-сборке это PCD token'ы 0x112 (Defines), 0x114 (DefinesExt), 0x113 (Defines64).
- Биты (из отладочного принтера `0x9c4e43f` / fileoff 0xb1bf):
  - **bit 19 маски 0 = FEATURE_IPU_DPM**
  - **bit 26 маски 1 (общий bit 58) = FEATURE_DS_IPUCLK**
- Маски по умолчанию (две ветви):
  - Phoenix2/HPT2 (`Phx2FixupSmuPlatformConfig`, fileoff 0xa46f → SetMaskA 0xa41b):
    `m0=0xfbf3f7ff, m1=0x0125fbf3, m2=0` → IPU_DPM=0, DS_IPUCLK=0.
  - Phoenix FP8/FP7/FP7r2 (`SmuFixupPlatformConfig`, fileoff 0xab68 → SetMaskB 0xa91b):
    `m0=0xfbebfffd, m1=0x07a5f2f3, m2=0` → IPU_DPM=1, DS_IPUCLK=1 (база).
- У нашей машины (Ryzen 7 7840HS, CPUID 0xA70F41, Phoenix FP8) BIOS должен
  выбирать ветвь SetMaskB и слать `SmuFixupPlatformConfig` с финальными масками
  около `m0=0xfbfbfffd` (bit20 GFX_DPM), `m1=0x07a5f2f3`, `m2=0`.
  То есть на уровне SMU IPU-фичи скорее всего уже включены.

### Второй скрытый патч Lenovo: `NbifFunctionIPU` = always false
- Функция-чекер `0x9c46641` (fileoff 0x33c1) читает фьюз `0x5d978` (bit20) и
  **всегда возвращает AL=0** (xor al,al), хотя логирует FALSE/TRUE.
- В GMK на её месте был `PcdGetBool(PcdCfgNbioIpuEnable)` (token 0x1fa).
- Чекер вызывается в `GnbSetTomPHX` (fileoff 0x3429) в двух местах (0x3869, 0x38e3)
  перед записью TOM2/TOM3 в **IPU IOMMU L1** по SMN:
  - `0x18e00210` (TOM value = TOP_MEM low | 0x7fffff, по коду)
  - `0x18e0021c/20` = IOHC TOM2 low/high (`0x13b10064/68`)
  - `0x18e0022c` = IOHC TOM3 (`0x13b10138`)
- В Lenovo эти записи **никогда не выполняются** из-за стаба → IPU IOMMU L1
  остаётся неинициализированным. В GMK при IPU enable они выполняются.
- Другой IPU-специфичной инициализации в прошивке нет (поиск по всем модулям:
  только AmdNbioPei). `NbioDisableEnableNbifDevice(9)` в Lenovo чистит
  intline bit9 (`0x1013a008`) и strap bit28 (`0x10135200`) — оба восстанавливаются.

### v5 (запущен/подготовлен)
- `/npuinit` v5: baseline-дампы IPU/ACP NBIF-окон, портов, intline, IOMMU L1;
  ECAM-пробы 65:00.1 через devmem; вкл. bit28+bit9 + rescan; повтор пропущенных
  TOM-записей 0x18e00210/1c/20/2c; SMU mailbox test + msg 0x05 с масками
  `0xfbfbfffd, 0x07a5f2f3, 0`.
