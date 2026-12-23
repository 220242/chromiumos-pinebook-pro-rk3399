#!/usr/bin/env bash
# Build a ChromiumOS disk image for the board in board.conf:
#   overlay  copy boards/<board>/overlay-<board> into the checkout
#   sdk      create or update the cros_sdk chroot
#   board    setup_board
#   packages cros build-packages
#   image    cros build-image, then export
#   export   copy the last built image to OUTPUT_DIR/images, with the board's
#            boot loader written into it, plus a .sha256
#   patch    fast path while porting: rebuild the packages in PATCH_PACKAGES,
#            install them into the last built image (with SELinux labels),
#            then export. Minutes instead of a full build_image.
#
# Usage: build/linux/build.sh [STAGE...]
#   With no stages, runs overlay sdk board packages image in order.
#   Example: build.sh packages image
#   Example: PATCH_PACKAGES=chromeos-base/chromeos-bsp-pinebook-pro-rk3399 \
#              build.sh overlay patch
# Settings: BOARD, CHROMIUMOS_ROOT, IMAGE_TYPE (base|dev|test), OUTPUT_DIR,
#           DRY_RUN (see common.sh).

# shellcheck source=build/linux/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

ALL_STAGES=(overlay sdk board packages image export patch)
DEFAULT_STAGES=(overlay sdk board packages image)
stages=("$@")
(( ${#stages[@]} )) || stages=("${DEFAULT_STAGES[@]}")
for s in "${stages[@]}"; do
  [[ " ${ALL_STAGES[*]} " == *" ${s} "* ]] || die "Unknown stage '${s}'. Stages: ${ALL_STAGES[*]}"
done
image_path >/dev/null  # validates IMAGE_TYPE early

start_log build
need_depot_tools
need_checkout
cd "${CHROMIUMOS_ROOT}" 2>/dev/null || missing "Cannot enter ${CHROMIUMOS_ROOT}"

info "Board: ${BOARD}, image type: ${IMAGE_TYPE}, stages: ${stages[*]}"

stage_overlay() {
  if [[ -d "${OVERLAY_SRC}" ]]; then
    # Copied, not symlinked: the chroot only sees files inside the checkout.
    info "Copying ${OVERLAY_SRC} -> ${OVERLAY_DST}"
    run mkdir -p "${OVERLAY_DST}"
    # Files portage creates there (e.g. a Manifest) are root-owned, so copy no
    # owner, group, permissions or times, and compare by content instead.
    run rsync -rlD --checksum --delete "${OVERLAY_SRC}/" "${OVERLAY_DST}/"
    # A checkout made on Windows can turn LF into CRLF, which breaks
    # profile.bashrc and the ebuilds in every package build. Look in the copy:
    # on a Windows drive grep can fail with "Cannot allocate memory".
    local crlf rc=0 checked="${OVERLAY_DST}"
    [[ "${DRY_RUN}" != "1" ]] || checked="${OVERLAY_SRC}"
    crlf="$(grep -rlI $'\r' "${checked}")" || rc=$?
    (( rc <= 1 )) || die "Could not check ${checked} for CRLF line endings"
    [[ -z "${crlf}" ]] || die "CRLF line endings in the overlay (re-checkout with LF, then run the overlay stage again):"$'\n'"${crlf}"
  elif [[ -d "${OVERLAY_DST}" ]]; then
    warn "No overlay in this repo; using the one already in ${OVERLAY_DST}"
  else
    missing "No board overlay for ${BOARD}. Create ${OVERLAY_SRC} (see docs/PORTING_GUIDE.md)."
  fi
}

stage_sdk() {
  info "Creating/updating the SDK chroot (first run downloads the SDK)"
  run cros_sdk --create
}

stage_board() {
  run cros_sdk -- setup_board --board="${BOARD}"
}

stage_packages() {
  run cros_sdk -- cros build-packages --board="${BOARD}"
}

stage_image() {
  # Rootfs verification is off so the image can be modified while porting.
  run cros_sdk -- cros build-image --board="${BOARD}" \
    --no-enable-rootfs-verification "${IMAGE_TYPE}"
  stage_export
}

# copy_out SRC DST SHA256: copy SRC to DST, replacing DST only once the copy is
# complete and has that checksum. Writing a large file to a Windows drive from
# WSL can fail with "Cannot allocate memory", so try a few times.
copy_out() {
  local src=$1 dst=$2 sum=$3 partial="$2.partial" try
  for try in 1 2 3; do
    if run cp "${src}" "${partial}"; then
      [[ "${DRY_RUN}" != "1" ]] || return 0
      info "Checking the copy"
      if [[ "$(sha256sum "${partial}" | cut -d' ' -f1)" == "${sum}" ]]; then
        run mv -f "${partial}" "${dst}"
        return
      fi
    fi
    warn "Copying to ${dst} failed (try ${try} of 3)"
    (( try == 3 )) || sleep 10
  done
  return 1
}

stage_export() {
  local src dst tmp sum=""
  src="$(image_path)"
  dst="${OUTPUT_DIR}/images/chromiumos-${BOARD}-${IMAGE_TYPE}.bin"
  if [[ "${DRY_RUN}" != "1" ]]; then
    [[ -f "${src}" ]] || die "No image at ${src}; run the image stage first"
  fi
  # Finish the image on the Linux file system, where the sparse copy, the
  # loader and the checksum are fast, then copy it out once.
  tmp="${CHROMIUMOS_ROOT}/.pinebook/export.bin"
  run mkdir -p "${tmp%/*}" "${OUTPUT_DIR}/images"
  run cp --sparse=always "${src}" "${tmp}"
  # The board's boot loader goes in front of the partitions (sector 64 on the
  # RK3399), so the copy in OUTPUT_DIR can be written to a card as is.
  local board_dir="${BOARD_CONF%/*}"
  local install_loader="${board_dir}/install-u-boot.sh"
  if [[ "${board_dir##*/}" == "${BOARD}" && -f "${install_loader}" ]]; then
    run env CHROMIUMOS_ROOT="${CHROMIUMOS_ROOT}" bash "${install_loader}" "${tmp}"
  fi
  if [[ "${DRY_RUN}" != "1" ]]; then
    sum="$(sha256sum "${tmp}" | cut -d' ' -f1)"
  fi
  copy_out "${tmp}" "${dst}" "${sum}" \
    || die "Could not copy the image to ${dst}; what was there is unchanged. The finished image is ${tmp}, the incomplete copy is ${dst}.partial"
  if [[ "${DRY_RUN}" != "1" ]]; then
    echo "${sum}  $(basename "${dst}")" > "${dst}.sha256"
  fi
  run rm -f "${tmp}"
  ok "Image: ${dst}"
  info "Next: build/linux/flash-microsd.sh /dev/sdX ${dst}"
}

stage_patch() {
  [[ -n "${PATCH_PACKAGES:-}" ]] || die "Set PATCH_PACKAGES to the packages to rebuild and install"
  local src
  src="$(image_path)"
  if [[ "${DRY_RUN}" != "1" ]]; then
    [[ -f "${src}" ]] || die "No image at ${src}; run the image stage once first"
  fi
  # shellcheck disable=SC2086  # PATCH_PACKAGES is a list of atoms
  # --usepkg: reuse binary packages a packages stage already built.
  run cros_sdk -- "emerge-${BOARD}" --usepkg --jobs="${JOBS}" ${PATCH_PACKAGES}
  # The chroot only sees files inside the checkout.
  run mkdir -p "${CHROMIUMOS_ROOT}/.pinebook"
  run cp "${REPO_ROOT}/build/linux/patch-image-inner.sh" "${CHROMIUMOS_ROOT}/.pinebook/"
  # shellcheck disable=SC2086
  run cros_sdk -- bash /mnt/host/source/.pinebook/patch-image-inner.sh \
    "${BOARD}" "/mnt/host/source/${src#"${CHROMIUMOS_ROOT}"/}" ${PATCH_PACKAGES}
  stage_export
}

for s in "${stages[@]}"; do
  info "=== ${s} ==="
  "stage_${s}"
done
ok "Build finished: ${stages[*]}"
