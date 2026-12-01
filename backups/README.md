# Backups (DO NOT DELETE)

| file | what |
|---|---|
| `stock.rom` | Full 8 MB stock AP firmware read on 2026-11-27. The unbrick image. |
| `vpd-fresh.bin` | Full 8 MB read; only RO_VPD needed (verified == stock.rom's RO_VPD). |

`stock.rom` sha256: 695f4b54e63f0dbc80e02eba606063b05748df61897f6a33579dc42607ad5071
`RO_VPD` sha256:   e76f89cb9ab3974ed8e8c5b74b4c4b9e98eb68c7f6748a3945c538890c844ba5

## Caveat on reading (SuzyQable + Ti50)

Reading flash makes the GSC assert EC_RST_L and take the SPI bus; the USB gadget
briefly drops ("LIBUSB_ERROR_NO_DEVICE" at the *end* of each run). That is normal.
The only non-deterministic region is **RW_MISC (0x577000-0x580000)**, which the EC
rewrites at runtime (~100 bytes differ per read). Everything else — including
RO_VPD, GBB, BOOTBLOCK, FMAP, COREBOOT — is byte-identical across reads.

Restore:
    ./bin/flashrom -p raiden_debug_spi:target=AP -w backups/stock.rom
