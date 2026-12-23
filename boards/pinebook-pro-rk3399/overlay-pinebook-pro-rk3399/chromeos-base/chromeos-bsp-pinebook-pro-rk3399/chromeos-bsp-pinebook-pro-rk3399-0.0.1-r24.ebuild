# Copyright 2026 The chromiumos-pinebook-pro-rk3399 Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=7

inherit appid cros-audio-configs udev

DESCRIPTION="Pinebook Pro board support: boot script, firmware, audio and the Pinebook app"
HOMEPAGE="https://github.com/220242/chromiumos-pinebook-pro-rk3399"

LICENSE="BSD-Google"
SLOT="0"
KEYWORDS="*"

S="${WORKDIR}"

# Services with nothing to do on this laptop, which only take memory and time
# at boot. "manual" (an upstart override) keeps a job from starting by itself;
# "sudo start JOB" and D-Bus activation still work. Nothing else in the image
# waits for these jobs. The TPM services stay: signing in needs them.
#  - modemmanager (and modemloggerd, which follows it): no cellular modem.
#  - fwupd: no device here has firmware it can update.
#  - p2p: shares system updates on the local network; this board gets none.
#  - secagentd: security events for managed company devices.
#  - traced (and traced_probes, which follows it): Perfetto system traces.
#  - vtpmd: a virtual TPM for virtual machines; without a TPM it exits and
#    restarts over and over.
#  - temp_logger: wakes up every minute to log what the Pinebook app shows.
UNUSED_JOBS="modemmanager fwupd p2p secagentd traced vtpmd temp_logger"

# U-Boot only goes into the board sysroot (/build/<board>/firmware), where
# install-u-boot.sh picks it up; it is not part of the rootfs.
DEPEND="sys-boot/pinebook-pro-u-boot"
# strace: bring-up only, for pinebook-startup-trace.
RDEPEND="
	dev-debug/strace
	chromeos-base/pinebook-control
	sys-firmware/ap6256-firmware
"
BDEPEND="dev-embedded/u-boot-tools"

src_compile() {
	mkimage -A arm64 -O linux -T script -C none -n "ChromiumOS Pinebook Pro" \
		-d "${FILESDIR}/boot.cmd" boot.scr || die
}

src_install() {
	# /etc/lsb-release app ID; build_image (build_dlc) requires one. This board
	# gets no updates from Google's update server, so the ID is our own.
	doappid "{16104C87-50AC-4034-B538-2268F617198E}" "CHROMEBOOK"

	insinto /boot/pinebook-pro
	doins boot.scr

	# Bring-up: every boot's logs go to logs/ on EFI-SYSTEM and FAT USB drives,
	# readable from Windows (install-u-boot.sh gives EFI-SYSTEM the Basic data
	# type).
	dosbin "${FILESDIR}/pinebook-boot-logs"
	# On VT2: sudo pinebook-collect (logs and hardware state to FAT).
	dosbin "${FILESDIR}/pinebook-collect"
	insinto /etc/init
	doins "${FILESDIR}/pinebook-boot-logs.conf"

	# Bring-up: run chromeos_startup under strace by installing
	# files/startup.override (not installed now that it boots; the TPM fix
	# came from such a trace).
	dosbin "${FILESDIR}/pinebook-startup-trace"

	# Sound: UCM for the ES8316 codec (card "rockchip,es8316-codec"), which
	# CRAS needs to use the speakers, the headphone jack and the microphone.
	install_audio_configs pinebook-pro-rk3399 "${FILESDIR}/audio-config"

	# The image's STATE is 5 GB; grow it into the rest of the card at boot,
	# leaving 25 GiB at the end for Android (pinebook-android).
	dosbin "${FILESDIR}/pinebook-grow-stateful"
	insinto /etc/init
	doins "${FILESDIR}/pinebook-grow-stateful.conf"

	# /dev/video-dec0 etc., where Chrome looks for the hardware codecs.
	udev_dorules "${FILESDIR}/50-media.rules"

	# The codec drivers before Chrome looks for them (hardware video decoding).
	insinto /etc/init
	doins "${FILESDIR}/pinebook-codecs.conf"

	# Memory, disk cache and read-ahead settings.
	dosbin "${FILESDIR}/pinebook-perf"
	doins "${FILESDIR}/pinebook-perf.conf"
	local job
	for job in ${UNUSED_JOBS}; do
		newins - "${job}.override" <<-EOF
			# Not needed on the Pinebook Pro (chromeos-bsp-pinebook-pro-rk3399).
			manual
		EOF
	done
}
