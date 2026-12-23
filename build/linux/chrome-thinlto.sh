#!/usr/bin/env bash
# Rebuild Chrome with ThinLTO (optimization across the whole program while
# linking) and put it into the last built image. Checks everything first,
# then needs no answers; expect most of a day on the project's PC.
#
# USE=chrome_cfi_thinlto also turns on control flow integrity (is_cfi), a
# hardening check. Both are Chromium's own defaults for official ChromeOS
# device builds; ChromiumOS turns them off unless a board asks for them.
#
# Usage: build/linux/chrome-thinlto.sh [--check]
#   --check   only check that the build could start; changes nothing
#
# If it stops (reboot, power cut, error), run it again: Chrome's compiler
# carries on from the files it has made, and a finished Chrome is not rebuilt.
#
# The new image goes to OUTPUT_DIR/chrome-thinlto/images/, so the current one
# in OUTPUT_DIR/images/ stays. Settings: see common.sh.

# shellcheck source=build/linux/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

# In braces, so that bash reads all of it now: this runs for most of a day, and
# updating the repository meanwhile must not change the running script.
{
ATOM=chromeos-base/chromeos-chrome
FLAG=chrome_cfi_thinlto
MIN_FREE_GB="${MIN_FREE_GB:-120}"
# Chromium counts 20 GB for one ThinLTO link and keeps 10 GB for the rest
# (build/toolchain/concurrent_links.gni).
MIN_MEMORY_GB="${MIN_MEMORY_GB:-40}"

check_only=""
case "${1:-}" in
  --check) check_only=1 ;;
  "") ;;
  *) die "Usage: chrome-thinlto.sh [--check]" ;;
esac

WORK="${CHROMIUMOS_ROOT}/.pinebook"
SWAP="${WORK}/chrome-thinlto.swap"
IMAGE_BACKUP="${WORK}/image-before-thinlto.bin"
PACKAGE_BACKUP="${WORK}/chrome-before-thinlto"
PACKAGES="${CHROMIUMOS_ROOT}/out/build/${BOARD}/packages/chromeos-base"
NEW_OUTPUT="${OUTPUT_DIR}/chrome-thinlto"

start_log chrome-thinlto
need_depot_tools
need_checkout
cd "${CHROMIUMOS_ROOT}" 2>/dev/null || missing "Cannot enter ${CHROMIUMOS_ROOT}"
image="$(image_path)"

# What emerge would do with Chrome and the flag; extra emerge options in $@.
pretend() {
  cros_sdk -- env USE="${FLAG}" "emerge-${BOARD}" --pretend --verbose --nodeps \
    --color=n --binpkg-respect-use=y "$@" "${ATOM}" </dev/null
}
# Does emerge's output on stdin list Chrome with the flag on ("-flag" is off)?
has_flag() { grep -E "^\[$1 .*${ATOM}-[0-9].*[\" ]${FLAG}[*%\" ]" >/dev/null; }

free_gb() { echo $(( $(df -Pk "$1" | awk 'NR==2 {print $4}') / 1024 / 1024 )); }
memory_gb() { awk '/^(MemTotal|SwapTotal):/ {s += $2} END {print int((s + 524288) / 1048576)}' /proc/meminfo; }

info "=== checks ==="
problems=0
problem() { printf '%s[FAIL]%s %s\n' "${_c_err}" "${_c_off}" "$*" >&2; problems=1; }

missing_gb=0
finished=""
if [[ "${DRY_RUN}" != "1" ]]; then
  if ! sudo -n true 2>/dev/null; then
    info "The build needs your Linux password once"
    sudo -v || die "sudo did not work"
  fi

  if pgrep -f '^[^ ]*python[0-9.]*( -[^ ]+)* ([^ ]*/)?cros_sdk( |$)' >/dev/null; then
    problem "Another ChromiumOS build or SDK shell is running; wait for it or close it"
  fi

  if [[ -f "${image}" ]]; then
    ok "Image to put Chrome into: $(readlink -f "${image}")"
  else
    problem "No image at ${image}; run build/linux/build.sh first"
  fi

  for dir in "${CHROMIUMOS_ROOT}" "${OUTPUT_DIR}"; do
    gb="$(free_gb "${dir}")"
    # Both can be the same Windows drive: the WSL disk grows on it.
    if (( gb >= MIN_FREE_GB )); then
      ok "${gb} GB free at ${dir}"
    else
      problem "Only ${gb} GB free at ${dir}; ${MIN_FREE_GB} GB are needed"
    fi
  done

  memory="$(memory_gb)"
  if (( memory >= MIN_MEMORY_GB )); then
    ok "${memory} GB of memory and swap"
  else
    missing_gb=$(( MIN_MEMORY_GB - memory ))
    info "${memory} GB of memory and swap; ${missing_gb} GB of swap will be added while Chrome builds"
  fi

  if (( ! problems )); then
    # The first use of the SDK can take a minute.
    plan="$(pretend)" || { echo "${plan}"; die "The SDK cannot plan the Chrome build"; }
    if has_flag ebuild <<< "${plan}"; then
      ok "Chrome: $(grep -oE "${ATOM}-[0-9][^: ]*" <<< "${plan}" | head -n1) with ${FLAG}"
    else
      echo "${plan}"
      problem "Portage does not turn ${FLAG} on"
    fi
    if pretend --usepkgonly 2>/dev/null | has_flag binary; then
      finished=1
      ok "Chrome with ThinLTO is already built; only the image is left"
    fi
  fi
fi
(( ! problems )) || die "Nothing was started. Fix the [FAIL] lines above and run it again."
if [[ -n "${check_only}" ]]; then
  ok "Ready. Run it without --check to build."
  exit 0
fi

run mkdir -p "${WORK}" "${NEW_OUTPUT}"

# cros_sdk needs sudo again after Chrome is built, hours from now.
keepalive=""
cleanup() {
  [[ -z "${keepalive}" ]] || kill "${keepalive}" 2>/dev/null || true
  if [[ -e "${SWAP}" ]]; then
    sudo -n swapoff "${SWAP}" 2>/dev/null || true
    # Still in use when there is no memory to take it back; the next run or a
    # restart of WSL frees it.
    grep -q "^${SWAP} " /proc/swaps || sudo -n rm -f "${SWAP}" || true
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
if [[ "${DRY_RUN}" != "1" ]]; then
  # No output, or its last sleep would keep the log open after the end.
  ( while sleep 60; do sudo -n true; done ) >/dev/null 2>&1 &
  keepalive=$!
fi

if [[ -z "${finished}" ]]; then
  info "=== Chrome ==="
  if (( missing_gb > 0 )); then
    run sudo rm -f "${SWAP}"
    run sudo fallocate -l "${missing_gb}G" "${SWAP}"
    run sudo chmod 0600 "${SWAP}"
    run sudo mkswap -q "${SWAP}"
    run sudo swapon "${SWAP}"
  fi
  # The new binary package replaces this one: keep it, building it took a day.
  if [[ ! -d "${PACKAGE_BACKUP}" ]] && compgen -G "${PACKAGES}/chromeos-chrome*" >/dev/null; then
    run rm -rf "${PACKAGE_BACKUP}.tmp"
    run mkdir -p "${PACKAGE_BACKUP}.tmp"
    run cp -R "${PACKAGES}"/chromeos-chrome* "${PACKAGE_BACKUP}.tmp/"
    run mv "${PACKAGE_BACKUP}.tmp" "${PACKAGE_BACKUP}"
  fi
  started=${SECONDS}
  info "Compiling Chrome since $(date '+%F %H:%M'); lines like [123/78000] show how far it is"
  run cros_sdk -- env USE="${FLAG}" "emerge-${BOARD}" --nodeps --oneshot --buildpkg \
    --quiet-build=n "${ATOM}" \
    || die "Chrome did not build. Run this again to carry on from here; the log is ${LOG_FILE}"
  ok "Chrome is built, $(( (SECONDS - started) / 3600 )) h $(( (SECONDS - started) / 60 % 60 )) min"
  if [[ "${DRY_RUN}" != "1" ]]; then
    pretend --usepkgonly | has_flag binary || die "The Chrome package has no ${FLAG}; the image was not changed"
  fi
fi

info "=== image ==="
# From now on this checkout builds Chrome with the flag; only now, so that an
# unfinished run does not make the next "packages" stage compile Chrome.
# shellcheck disable=SC2016  # expanded by the shell in the SDK
run cros_sdk -- sudo sh -c 'mkdir -p "$1" && echo "$2" > "$1/pinebook-chrome-thinlto"' sh \
  "/build/${BOARD}/etc/portage/package.use" "${ATOM} ${FLAG}"

# The patch stage changes the image in place; put it back if that fails,
# for example when Chrome does not fit.
run cp --sparse=always "${image}" "${IMAGE_BACKUP}.tmp"
run mv -f "${IMAGE_BACKUP}.tmp" "${IMAGE_BACKUP}"
if ! run env OUTPUT_DIR="${NEW_OUTPUT}" PATCH_PACKAGES="${ATOM}" \
    BOARD="${BOARD}" CHROMIUMOS_ROOT="${CHROMIUMOS_ROOT}" DEPOT_TOOLS="${DEPOT_TOOLS}" \
    IMAGE_TYPE="${IMAGE_TYPE}" JOBS="${JOBS}" DRY_RUN="${DRY_RUN}" \
    bash "${REPO_ROOT}/build/linux/build.sh" patch; then
  run cp --sparse=always "${IMAGE_BACKUP}" "${image}"
  die "Chrome is built, but putting it into the image failed; the image is as before. Run this again after fixing it."
fi

ok "Done. New image: ${NEW_OUTPUT}/images/chromiumos-${BOARD}-${IMAGE_TYPE}.bin"
info "The image without ThinLTO is still in ${OUTPUT_DIR}/images/"
exit 0
}
