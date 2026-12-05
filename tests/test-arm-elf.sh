#!/bin/sh
set -u

ROOT_DIR=$(CDPATH= cd "$(dirname "$0")/.." 2>/dev/null && pwd) || exit 1
. "$ROOT_DIR/lib/elf.sh"

fail() { printf 'not ok - %s\n' "$1" >&2; exit 1; }
ok() { printf 'ok - %s\n' "$1"; }

TMP=$(mktemp -d /tmp/uu-wol-helper-arm-elf-test.XXXXXX) || exit 1
trap 'rm -rf "$TMP"' 0 HUP INT TERM
mkdir -p "$TMP/stage/files"

# Minimal 40-byte ARM EABI5 ELF header fixture (not an executable runtime).
# ELF32, little-endian, executable, EM_ARM (40), e_flags=0x05000200 (EABI5).
{
    printf '\177ELF\001\001\001\000'
    printf '\000\000\000\000\000\000\000\000'
    printf '\002\000'
    printf '\050\000'
    printf '\001\000\000\000'
    printf '\000\000\000\000\000\000\000\000\000\000\000\000'
    printf '\000\002\000\005'
} > "$TMP/good"
[ "$(wc -c < "$TMP/good")" -eq 40 ] || fail "ARM ELF fixture must be 40 bytes"

uu_check_armv7_elf "$TMP/good" || fail "valid ARM EABI5 little-endian header rejected"
ok "accept correct ARM EABI5 ELF header"

for name in uuplugin xuplugin-guardian xtables-nft-multi; do
    cp "$TMP/good" "$TMP/stage/files/$name"
done
uu_check_stage_armv7_elf "$TMP/stage" || fail "valid ARM stage rejected"
ok "accept stage with three ARM ELF headers"

# Byte 5 = ELF data encoding; 2 means big-endian.
cp "$TMP/good" "$TMP/big"
printf '\002' | dd of="$TMP/big" bs=1 seek=5 conv=notrunc 2>/dev/null
if uu_check_armv7_elf "$TMP/big"; then fail "big-endian ELF accepted"; fi
ok "reject big-endian ELF"

cp "$TMP/good" "$TMP/class64"
printf '\002' | dd of="$TMP/class64" bs=1 seek=4 conv=notrunc 2>/dev/null
if uu_check_armv7_elf "$TMP/class64"; then fail "ELF64 accepted"; fi
ok "reject ELF64"

cp "$TMP/good" "$TMP/x86"
printf '\003' | dd of="$TMP/x86" bs=1 seek=18 conv=notrunc 2>/dev/null
if uu_check_armv7_elf "$TMP/x86"; then fail "non-ARM ELF accepted"; fi
ok "reject non-ARM machine"

# Byte 39 is the EABI version byte of e_flags; 4 is not EABI5.
cp "$TMP/good" "$TMP/eabi4"
printf '\004' | dd of="$TMP/eabi4" bs=1 seek=39 conv=notrunc 2>/dev/null
if uu_check_armv7_elf "$TMP/eabi4"; then fail "non-EABI5 ARM ELF accepted"; fi
ok "reject wrong ARM EABI version"

dd if="$TMP/good" of="$TMP/truncated" bs=1 count=20 2>/dev/null
if uu_check_armv7_elf "$TMP/truncated"; then fail "truncated ELF accepted"; fi
ok "reject truncated ELF"

cp "$TMP/x86" "$TMP/stage/files/xuplugin-guardian"
if uu_check_stage_armv7_elf "$TMP/stage" >/dev/null 2>&1; then
    fail "stage containing wrong-architecture guardian accepted"
fi
ok "reject stage with mismatched guardian"

# Missing both readers must fail before staging downloads anything.
# A shell-only dirname keeps this fixture independent of host binaries.
mkdir -p "$TMP/minimal-bin"
cat > "$TMP/minimal-bin/dirname" <<'EOF'
#!/bin/sh
case "$1" in
    */*) dir=${1%/*}; [ -n "$dir" ] || dir=/ ;;
    *) dir=. ;;
esac
printf '%s\n' "$dir"
EOF
chmod +x "$TMP/minimal-bin/dirname"
out=$(PATH="$TMP/minimal-bin" UU_STAGE_DIR="/tmp/uu-wol-helper-arm-elf-noreader-$$" /bin/sh "$ROOT_DIR/scripts/stage-package.sh" openwrt-arm 2>&1)
rc=$?
if [ "$rc" -ne 4 ] || ! printf '%s\n' "$out" | grep -F "ARM stage requires od or hexdump" >/dev/null 2>&1; then
    fail "missing reader must produce actionable pre-download error"
fi
if [ -e "/tmp/uu-wol-helper-arm-elf-noreader-$$" ]; then
    fail "missing reader must not write stage files"
fi
ok "no reader: refuse ARM stage before download"

printf 'all ARM ELF guard tests passed\n'
