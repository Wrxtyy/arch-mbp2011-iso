Arch Linux Live ISO — MacBook Pro 2011 (Sandy Bridge / HD 3000)
================================================================

После установки базовой Arch Linux и входа в arch-chroot / установленную систему
скопируйте (при необходимости) каталог /opt/mbp2011-repo и скрипт setup-mbp2011.sh
в целевую систему и выполните:

  /usr/local/share/mbp2011/setup-mbp2011.sh --with-xfce --user <имя_пользователя>

Скрипт:
- временно подключает /opt/mbp2011-repo для установки mbpfan и затем удаляет [mbp2011] из /etc/pacman.conf;
- устанавливает linux-lts, linux-lts-headers, dkms, broadcom-wl-dkms, intel-ucode, графику, звук, TLP и утилиты;
- настраивает охлаждение (mbpfan), модули ядра, загрузчик (GRUB / systemd-boot), zram, sysctl, SSD-планировщик и X11;
- устанавливает двухкомпонентный mac-power + /etc/sudoers.d/mac-power.

ВНИМАНИЕ: скрипт добавляет mitigations=off в параметры ядра (отключает защиту от Spectre/Meltdown).
