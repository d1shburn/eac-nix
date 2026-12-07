usage() {
  printf '%s\n' 'Usage: eac-nix-esp install ESP SYSTEM | eac-nix-esp {status|remove} ESP'
  exit 2
}

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

(( $# >= 2 )) || usage
operation=$1
esp=$(realpath -e -- "$2")
(( EUID == 0 )) || die "Run as root."
[[ $(findmnt -rn -o FSTYPE --mountpoint "$esp") == vfat ]] ||
  die "ESP must be a mounted vfat filesystem."
[[ -d /sys/firmware/efi ]] || die "Boot the normal system in UEFI mode first."

exec 9>/run/eac-nix-esp.lock
flock -x 9
entry="$esp/loader/entries/eac-nix-gaming.conf"
previous="$esp/loader/entries/eac-nix-previous.conf"
assets="$esp/EFI/eac-nix"
roots=/nix/var/nix/gcroots/eac-nix

case "$operation" in
  install)
    (( $# == 3 )) || usage
    system=$(realpath -e -- "$3")
    [[ $system =~ ^/nix/store/[0-9a-z]{32}-[a-zA-Z0-9._+-]+$ ]] ||
      die "SYSTEM must resolve to a Nix Store system closure."
    [[ -x $system/init && -f $system/initrd && -f $system/kernel-params ]] ||
      die "Incomplete boot closure."
    [[ ! -e $system/append-initrd-secrets ]] || die "Initrd secrets are unsupported."
    params=$(<"$system/kernel-params")
    [[ $params != *$'\n'* && $params != *$'\r'* ]] || die "Invalid kernel command line."
    for required in lockdown=integrity module.sig_enforce=1 iommu.passthrough=0 \
      intel_iommu=on sysctl.kernel.kexec_load_disabled=1 lsm=landlock,lockdown,yama,integrity,bpf; do
      [[ " $params " == *" $required "* ]] || die "Missing EAC parameter: $required"
    done
    sbverify --cert "$EAC_NIX_CERT" "$system/kernel"
    sbverify --cert "$EAC_NIX_CERT" "$EAC_NIX_LOADER"

    generation=$(basename "$system")
    entry_content=$(printf 'title EAC Gaming\nlinux /EFI/eac-nix/%s/linux.efi\ninitrd /EFI/eac-nix/%s/initrd\noptions init=%s/init %s' \
      "$generation" "$generation" "$system" "$params")
    if [[ $(readlink "$roots/$generation" || true) == "$system" ]] &&
      cmp -s -- "$entry" <(printf '%s\n' "$entry_content") &&
      cmp -s -- "$system/kernel" "$assets/$generation/linux.efi" &&
      cmp -s -- "$system/initrd" "$assets/$generation/initrd" &&
      cmp -s -- "$EAC_NIX_LOADER" "$assets/systemd-bootx64.efi"; then
      exit 0
    fi

    mkdir -p "$roots" "$assets/$generation" "$(dirname "$entry")"
    if [[ $(readlink "$roots/$generation" || true) != "$system" ]]; then
      ln -sfn "$system" "$roots/$generation"
    fi
    for pair in kernel:linux.efi initrd:initrd; do
      src="$system/${pair%:*}"
      dest="$assets/$generation/${pair#*:}"
      if ! cmp -s -- "$src" "$dest"; then
        install -m644 -- "$src" "$dest.tmp"
        cmp -- "$src" "$dest.tmp"
        mv -fT -- "$dest.tmp" "$dest"
      fi
    done
    entry_tmp=$(mktemp "$(dirname "$entry")/.eac-nix.XXXXXXXX")
    loader_tmp=
    previous_tmp=
    trap 'rm -f -- "$entry_tmp" ${loader_tmp:+"$loader_tmp"} ${previous_tmp:+"$previous_tmp"}' EXIT
    if ! cmp -s -- "$EAC_NIX_LOADER" "$assets/systemd-bootx64.efi"; then
      loader_tmp=$(mktemp "$assets/.loader.XXXXXXXX")
      cat "$EAC_NIX_LOADER" > "$loader_tmp"
      sbverify --cert "$EAC_NIX_CERT" "$loader_tmp"
    fi
    printf '%s\n' "$entry_content" > "$entry_tmp"
    if [[ -f $entry ]]; then
      old_kernel=$(sed -n 's|^linux /EFI/eac-nix/\([a-zA-Z0-9._+-]*\)/linux\.efi$|\1|p' "$entry")
      if [[ $old_kernel =~ ^[a-z0-9]{32}-[a-zA-Z0-9._+-]+$ && $old_kernel != "$generation" && -f $assets/$old_kernel/initrd ]] &&
        sbverify --cert "$EAC_NIX_CERT" "$assets/$old_kernel/linux.efi"; then
        previous_tmp=$(mktemp "$(dirname "$entry")/.eac-nix.XXXXXXXX")
        sed '1s/^title EAC Gaming$/title EAC Gaming (previous)/' "$entry" > "$previous_tmp"
      fi
    fi
    sync -f "$esp"
    if [[ -n $loader_tmp ]]; then
      mv -fT -- "$loader_tmp" "$assets/systemd-bootx64.efi"
    fi
    if [[ -n $previous_tmp ]]; then
      mv -fT -- "$previous_tmp" "$previous"
    fi
    sync -f "$esp"
    mv -fT -- "$entry_tmp" "$entry"
    sync -f "$esp"
    ;;
  status)
    (( $# == 2 )) || usage
    for path in "$entry" "$previous" "$assets" "$roots"; do
      if [[ -e $path ]]; then
        ls -ld -- "$path"
        if [[ -d $path ]]; then
          ls -1A -- "$path"
        elif [[ $path == *.conf ]]; then
          sed -n '/^linux /p' "$path"
        fi
      fi
    done
    ;;
  remove)
    (( $# == 2 )) || usage
    rm -f -- "$entry" "$previous"
    sync -f "$esp"
    rm -rf -- "$assets" "$roots"
    sync -f "$esp"
    ;;
  *) usage ;;
esac
