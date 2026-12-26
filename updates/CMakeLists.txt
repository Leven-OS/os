# SPDX-FileCopyrightText: 2026 Leven OS contributors
# SPDX-License-Identifier: GPL-3.0-or-later
# Boot-time system update and rollback, only on a versioned install (leven.version)
install(PROGRAMS leven-version leven-updates leven-updates-approve leven-updates-check DESTINATION lib/leven-updates)
file(GLOB INTRO ${CMAKE_CURRENT_SOURCE_DIR}/intro/*.png)
install(FILES ${INTRO} intro/leven.plymouth intro/leven.script DESTINATION share/plymouth/themes/leven)
install(FILES grub.cfg DESTINATION share/leven-updates)
install(DIRECTORY start/ DESTINATION share/leven-updates/theme)
install(FILES services/leven-version-start.service services/leven-version-confirm.service services/leven-version-watcher.timer services/leven-version-watcher.service
    services/leven-updates-installation.service services/leven-updates-download.service services/leven-updates-download.timer DESTINATION lib/systemd/system)
install(FILES services/emergency.conf DESTINATION lib/systemd/system/emergency.service.d RENAME leven-version.conf)
configure_file(updates.policy.in ${CMAKE_CURRENT_BINARY_DIR}/${PROJECT_ID}.updates.policy @ONLY)
install(FILES ${CMAKE_CURRENT_BINARY_DIR}/${PROJECT_ID}.updates.policy DESTINATION share/polkit-1/actions)
install(CODE "file(MAKE_DIRECTORY \$ENV{DESTDIR}\${CMAKE_INSTALL_PREFIX}/lib/systemd/system/system-update.target.wants)
    file(CREATE_LINK ../leven-updates-installation.service \$ENV{DESTDIR}\${CMAKE_INSTALL_PREFIX}/lib/systemd/system/system-update.target.wants/leven-updates-installation.service SYMBOLIC)")
