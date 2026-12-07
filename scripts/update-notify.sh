[[ -r $status_file ]] && IFS= read -r status < "$status_file" || exit 0

case "$status" in
  building)
    icon=system-software-update
    title="Preparing EAC Gaming"
    body="Nix is building the boot configuration in the background."
    ;;
  ready)
    icon=dialog-information
    title="EAC Gaming is ready"
    body="The boot configuration is ready for your next restart."
    ;;
  failed)
    icon=dialog-error
    title="EAC Gaming update failed"
    body="See the eac-nix-update service log for details."
    ;;
  firmware-failed)
    icon=dialog-warning
    title="EAC Gaming was updated"
    body="The UEFI entry could not be registered. See the eac-nix-update service log."
    ;;
  *) exit 0 ;;
esac

timeout 5s notify-send --app-name='EAC Gaming' --icon="$icon" "$title" "$body" || true
