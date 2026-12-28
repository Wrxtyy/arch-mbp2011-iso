# Arch Linux ISO & Post-Install for MacBook Pro 2011

Сборка загрузочного образа Arch Linux (`linux-lts`, Intel HD 3000 / Sandy Bridge, Broadcom BCM4331) и скрипт настройки целевой системы с профилями питания TLP + `mac-power`.

## Состав проекта

- `scripts/setup-mbp2011.sh` — настройка установленной Arch Linux (поддерживает `--with-xfce`, `--user <имя>`, запуск в chroot и на живой системе).
- `scripts/mac-power-root` — привилегированный помощник (`/usr/local/libexec/mac-power-root`, строгий allowlist).
- `scripts/mac-power` — пользовательская утилита (`/usr/local/bin/mac-power`) для переключения `max` / `bal` / `eco`, `status`, `calibrate-gpu`.
- `scripts/build-iso.sh` — сборка Live ISO через `archiso` с предсобранным `/opt/mbp2011-repo` (`mbpfan`).
- `scripts/build-local-docker.sh` — резервная локальная сборка ISO в Docker (`archlinux:latest`).
- `.github/workflows/build-iso.yml` — сборка и публикация `.iso` + `.sha256` в GitHub Releases.

## Использование после установки Arch Linux

```bash
sudo /root/setup-mbp2011.sh --with-xfce --user <username>
```

Без `--with-xfce` окружение Xfce и LightDM ставятся только если в системе ещё не обнаружено другое DE.

## Управление питанием

```bash
mac-power max
mac-power bal
mac-power eco
mac-power eco --keep-bt --keep-brightness
mac-power status
sudo mac-power calibrate-gpu
```

## Примечания безопасности

- В параметры ядра добавляется `mitigations=off`, что отключает аппаратные смягчения уязвимостей CPU по сторонним каналам (Spectre/Meltdown). Удалите параметр из конфигурации загрузчика, если требуется стандартная защита.
- Для `/etc/sudoers.d/mac-power` разрешается запуск только `/usr/local/libexec/mac-power-root`, внутри которого действует строгий allowlist аргументов.
