die() {
  printf '%s\n' "$*" >&2
  exit 1
}

mode=${1:-next}
if (( $# > 1 )) || [[ $mode != next && $mode != --register ]]; then
  die "Usage: sudo eac-nix-boot-next [--register]"
fi
(( EUID == 0 )) || die "Run as root."
exec 9>/run/eac-nix-esp.lock
flock -x 9
test -s "$esp/loader/entries/eac-nix-gaming.conf" || die "Deploy EAC first."
test -s "$esp/EFI/eac-nix/systemd-bootx64.efi" || die "The EAC EFI loader is missing."
device=$(findmnt -rn -o SOURCE --mountpoint "$esp")
partuuid=$(lsblk -dnro PARTUUID "$device")
[[ $partuuid =~ ^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$ ]] ||
  die "The ESP must be on a GPT partition."
entries=$(efibootmgr -v)

matches=()
active=
loader='\EFI\eac-nix\systemd-bootx64.efi'
for_line='^Boot([[:xdigit:]]{4})(\*)?[[:space:]]'
while IFS= read -r line; do
  lower=${line,,}
  if [[ $lower == *",gpt,${partuuid,,},"* &&
        ( $lower == *"/${loader,,}" || $lower == *"/${loader,,}"[[:space:]]* ||
          $lower == *"/file(${loader,,})"* ) && $line =~ $for_line ]]; then
    matches+=("${BASH_REMATCH[1]}")
    active=${BASH_REMATCH[2]}
  fi
done <<< "$entries"

if [[ $mode == --register && ${#matches[@]} == 0 ]]; then
  parent=$(lsblk -dnro PKNAME "$device")
  disk="/dev/$parent"
  partition=$(lsblk -dnro PARTN "$device")
  [[ -b $disk && $partition =~ ^[1-9][0-9]*$ ]] ||
    die "Cannot determine the disk and partition for the mounted ESP."
  efibootmgr --create-only --disk "$disk" --part "$partition" \
    --label 'NixOS EAC Gaming' --loader "$loader"
  exit 0
fi

(( ${#matches[@]} == 1 )) || die "Expected one active EAC firmware entry on the mounted ESP."
[[ $active == '*' ]] || die "The EAC firmware entry on the mounted ESP is inactive."
[[ $mode != --register ]] || exit 0
[[ $entries != BootNext:* && $entries != *$'\n'BootNext:* ]] ||
  die "A firmware BootNext is already configured."
efibootmgr --bootnext "${matches[0]}"
printf '%s\n' "The next boot uses the CachyOS loader. Select EAC Gaming in its menu."
