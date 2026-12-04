die() {
  printf '%s\n' "$*" >&2
  exit 1
}

(( $# == 0 )) || die "Usage: sudo eac-nix-boot-next"
(( EUID == 0 )) || die "Run as root."
test -s "$esp/loader/entries/eac-nix-gaming.conf" || die "Deploy EAC first."
test -s "$esp/EFI/eac-nix/systemd-bootx64.efi" || die "The EAC EFI loader is missing."
device=$(findmnt -rn -o SOURCE --mountpoint "$esp")
partuuid=$(lsblk -dnro PARTUUID "$device")
test -n "$partuuid" || die "The ESP has no partition UUID."
entries=$(efibootmgr -v)
[[ $entries != BootNext:* && $entries != *$'\n'BootNext:* ]] ||
  die "A firmware BootNext is already configured."

matches=()
for_line='^Boot([[:xdigit:]]{4})\*[[:space:]]'
while IFS= read -r line; do
  if [[ $line =~ $for_line && ${line,,} == *",gpt,${partuuid,,},"* &&
        ${line,,} == *'\efi\eac-nix\systemd-bootx64.efi'* ]]; then
    matches+=("${BASH_REMATCH[1]}")
  fi
done <<< "$entries"
(( ${#matches[@]} == 1 )) || die "Expected one active EAC firmware entry on the mounted ESP."
efibootmgr --bootnext "${matches[0]}"
printf '%s\n' "The next boot uses the CachyOS loader. Select EAC Gaming in its menu."
