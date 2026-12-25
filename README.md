# Загрузка Linux на ARM в QEMU

> Я собираю систему на Mac, поэтому подготовил Docker-образ с инструментами для сборки и запуска QEMU. На Linux всё можно повторить прямо в терминале без Docker. Отличается только подготовка среды.

В этой работе соберём Linux для платы `vexpress-a9` с процессором Cortex-A9. Сначала запустим загрузчик и прямо из его консоли посмотрим содержимое виртуальной SD-карты. Затем загрузим ядро и проследим, как Linux переходит из временной файловой системы в основную.

Проследим все четыре этапа загрузки.

**U-Boot -> Linux -> initramfs -> rootfs**

В конце запишем файл на карту, выключим виртуальную машину и попробуем прочитать этот файл после повторного запуска.

## Содержание

1. [Подготовка среды](#подготовка-среды)
   - [macOS](#macos)
   - [Linux](#linux)
   - [Проверка инструментов](#проверка-инструментов)
2. [Загрузка исходников](#загрузка-исходников)
3. [Сборка U-Boot](#сборка-u-boot)
4. [Сборка BusyBox](#сборка-busybox)
5. [Сборка ядра Linux](#сборка-ядра-linux)
   - [Конфигурация ядра](#конфигурация-ядра)
   - [Подготовка описания платы](#подготовка-описания-платы)
6. [Создание initramfs](#создание-initramfs)
7. [Создание rootfs](#создание-rootfs)
8. [Подготовка SD-карты](#подготовка-sd-карты)
9. [Запуск QEMU](#запуск-qemu)
10. [Загрузка системы](#загрузка-системы)
    - [Чтение файлов с карты в U-Boot](#чтение-файлов-с-карты-в-u-boot)
    - [Запуск ядра](#запуск-ядра)
    - [Переход из initramfs в rootfs](#переход-из-initramfs-в-rootfs)
11. [Проверка результата](#проверка-результата)
12. [Повторная сборка и запуск](#повторная-сборка-и-запуск)
13. [Возможные ошибки](#возможные-ошибки)

---

## Подготовка среды

Скачиваем проект и открываем терминал в каталоге, в котором находятся [Dockerfile](Dockerfile), [Makefile](Makefile) и [src](src). Если скачали ZIP-архив, сначала распаковываем его. Лучше выбрать путь без пробелов, например `~/projects/vexpress-a9`.

```sh
pwd
ls Dockerfile Makefile src/boot.cmd
```

Если видим имена всех трёх файлов, можно начинать. Выбираем **один** из двух вариантов подготовки. Дальше команды будут общими.

### macOS

Сначала проверим, что уже установлено на Mac.

```sh
git --version
make --version
docker --version
docker info
```

Если `git` и `make` уже работают, пропускаем установку Command Line Tools. Если их нет, выполняем следующую команду и подтверждаем установку в открывшемся окне.

```sh
xcode-select --install
```

Если команды `docker` нет, устанавливаем [Docker Desktop](https://docs.docker.com/desktop/setup/install/mac-install/). Если версия выводится, но `docker info` не может подключиться к Docker, запускаем приложение и ждём завершения запуска.

```sh
open -a Docker
docker info
```

Должен получиться примерно такой вывод в терминале:

![Версии Git, make, docker](images/01-macos-setup.png)

> На Mac у меня уже есть часть инструментов.  
Для самой лабораторной удобно держать кросс-компилятор, QEMU и утилиты для работы с ext4 внутри одного контейнера.   
На Apple Silicon оставляем архитектуру контейнера по умолчанию. Целевая плата у нас 32-битная, её укажем отдельно при сборке.

#### Как собрать образ только с инструментами

В конце `Dockerfile` уже прописана автоматическая сборка всей лабораторной. Чтобы пройти её самостоятельно, возьмём начало файла до первой инструкции `COPY`. Сначала посмотрим, что попадёт в образ.

```sh
sed '/^COPY /,$d' Dockerfile
```

Последними строками должны быть `WORKDIR /lab` и `ENV ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf-`. Передаём эту часть Dockerfile команде `docker build` через стандартный ввод.

```sh
sed '/^COPY /,$d' Dockerfile | docker build -t vexpress-tools -
```

![Сборка docker-образа](images/02-build-docker-image.png)

Теперь запускаем контейнер. Команду выполняем **из корня проекта на Mac**.

```sh
docker run -it --name vexpress-lab \
    -v "$PWD/src:/lab/src:ro" \
    -v "$PWD/Makefile:/lab/Makefile:ro" \
    vexpress-tools bash
```

Откроется терминал внутри контейнера. Проверим, что попали в нужный каталог.

```sh
pwd
ls Makefile src/boot.cmd
```

Текущим каталогом будет `/lab`. Папка `src` и Makefile доступны с Mac в режиме чтения. Если нужно поправить файл, открываем его в редакторе на Mac. Исходники ядра, промежуточные файлы и SD-карта будут храниться внутри контейнера.

> Если закрыли оболочку командой `exit`, вернуться можно через `docker start -ai vexpress-lab`. Если контейнер ещё работает, во втором терминале используем `docker exec -it vexpress-lab bash`. Повторно выполнять `docker run` с тем же именем не нужно.

Переходим к [проверке инструментов](#проверка-инструментов). Дальше до запуска виртуальной машины все команды выполняем **внутри контейнера**.

### Linux

На Linux можно выполнить работу без контейнера. Открываем Bash в корне проекта. Сначала проверим, каких команд не хватает.

```bash
export PATH="/usr/sbin:/sbin:$PATH"
for tool in git make gcc arm-linux-gnueabihf-gcc qemu-system-arm \
            curl tar bison flex bc cpio gzip mkfs.ext4 debugfs \
            fdtget fdtput readelf file python3; do
    command -v "$tool" || echo "Не найдено: $tool"
done
```

Если вместо пути получили `Не найдено`, устанавливаем соответствующий пакет. У некоторых утилит имя пакета отличается от имени команды.

| Что проверяем | Какой пакет нужен в системе с APT |
| --- | --- |
| `gcc`, `make` | `build-essential` |
| `arm-linux-gnueabihf-gcc` | `gcc-arm-linux-gnueabihf` |
| Заголовочные файлы и библиотеки для ARM | `libc6-dev-armhf-cross` |
| `qemu-system-arm` | `qemu-system-arm` |
| `fdtget`, `fdtput` | `device-tree-compiler` |
| `mkfs.ext4`, `debugfs` | `e2fsprogs` |

Для Linux с APT ниже приведён полный список зависимостей. Если часть уже установлена, `--no-upgrade` оставит установленные пакеты на текущих версиях. В других дистрибутивах названия пакетов могут отличаться.

```sh
sudo apt-get update
sudo apt-get install --no-upgrade --no-install-recommends \
    git ca-certificates curl xz-utils bzip2 gzip cpio file \
    build-essential gcc-arm-linux-gnueabihf libc6-dev-armhf-cross \
    bc bison flex pkg-config libssl-dev python3 python3-setuptools \
    python3-pyelftools device-tree-compiler e2fsprogs qemu-system-arm
```

На этом установка закончена. Для дальнейшей работы на Linux достаточно прав обычного пользователя. Мы будем записывать данные в файл образа внутри проекта, физические диски трогать не придётся.

### Проверка инструментов

С этого момента команды одинаковые для обеих систем. Проверяем, что находимся в каталоге с `Makefile` и `src`. Сохраним путь к нему в переменной `LAB`, чтобы после сборки каждого компонента возвращаться в корень проекта.

```bash
export LAB="$PWD"
export PATH="/usr/sbin:/sbin:$PATH"
export ARCH=arm
export CROSS_COMPILE=arm-linux-gnueabihf-
export JOBS=4
```

- `ARCH=arm` выбирает 32-битную архитектуру ARM для сборки ядра и загрузчика.
- `CROSS_COMPILE` задаёт начало имён программ. Например, к `arm-linux-gnueabihf-` добавляется `gcc`, и получается имя кросс-компилятора. Дефис в конце оставляем.
- `JOBS=4` позволяет запускать четыре задачи сборки одновременно. Если памяти мало, можно указать `2`.

Переменные действуют в текущем терминале. Если продолжаете работу в новом терминале, вернитесь в корень проекта и повторите блок выше.

```bash
git --version
qemu-system-arm --version | head -1
arm-linux-gnueabihf-gcc --version | head -1
qemu-system-arm -machine help | grep vexpress-a9
arm-linux-gnueabihf-gcc -dumpmachine
```

В списке плат должна быть строка `vexpress-a9`, а последняя команда должна вывести `arm-linux-gnueabihf`.

В результате должен получиться такой вывод:

![Проверка установленных инструментов](images/03-tools-check.png)

> Проверку проводил внутри Docker-образа

Проверим ещё один момент. Для BusyBox потребуется статическая библиотека C под ARM. Если установлен только компилятор, проблема может обнаружиться в самом конце сборки. Попробуем заранее собрать простую программу.

```sh
mkdir -p build
printf 'int main(void) { return 0; }\n' | \
    arm-linux-gnueabihf-gcc -static -x c - -o build/arm-test
file build/arm-test
```

В результате ищем `ELF 32-bit`, `ARM` и `statically linked`. Запускать эту программу на компьютере не нужно. Если компоновщик не нашёл `-lc` или `crt1.o`, проверяем установку `libc6-dev-armhf-cross`.

![Проверка установленной библиотеки C](images/04-c-check.png)

## Загрузка исходников

Будем собирать три проекта. Для воспроизведения работы взял конкретные версии и сохранил контрольные суммы архивов в [src/fetch.sh](src/fetch.sh).

| Что скачиваем | Назначение | Куда распакуем |
| --- | --- | --- |
| [Linux 7.3.11](https://cdn.kernel.org/pub/linux/kernel/v7.x/) | Стабильный выпуск ядра и описание платы | `build/linux` |
| [U-Boot 2024.10](https://ftp.denx.de/pub/u-boot/) | Загрузчик, с которого начнётся работа виртуальной машины | `build/uboot` |
| [BusyBox 1.36.1](https://busybox.net/downloads/) | Оболочка, программа `init` и UNIX-утилиты | `build/busybox` |

Создаём каталоги. В `build/downloads` будут лежать архивы, в `build` будем собирать программы, а в `out` сложим готовые файлы.

```bash
mkdir -p build/downloads build/linux build/uboot build/busybox out
cd build/downloads

curl -fL --retry 3 -O https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-7.3.11.tar.xz
curl -fL --retry 3 -O https://sources.buildroot.net/uboot/u-boot-2024.10.tar.bz2
curl -fL --retry 3 -O https://busybox.net/downloads/busybox-1.36.1.tar.bz2
```

Сравним SHA-256 скачанных файлов с контрольными суммами. Выполняем команду из каталога `build/downloads` целиком, включая последнюю строку `EOF`.

```bash
sha256sum -c <<'EOF'
8113b22d40f3b971283e134e5c666b3ad7f3874d9c1e9bbc0356ca3ff6cfc65e  linux-7.3.11.tar.xz
b28daf4ac17e43156363078bf510297584137f6df50fced9b12df34f61a92fb0  u-boot-2024.10.tar.bz2
b8cc24c9574d809e7279c3be349795c5d5ceb6fdf19ca709f80cde50e47de314  busybox-1.36.1.tar.bz2
EOF
```

![Скачивание и проверка исходников](images/05-download-req-files.png)

У каждого архива должно быть `OK`. Если хотя бы одна сумма не совпала, скачиваем соответствующий архив заново. После проверки распаковываем исходники.

```bash
cd "$LAB"
tar -xf build/downloads/linux-7.3.11.tar.xz -C build/linux --strip-components=1
tar -xf build/downloads/u-boot-2024.10.tar.bz2 -C build/uboot --strip-components=1
tar -xf build/downloads/busybox-1.36.1.tar.bz2 -C build/busybox --strip-components=1
ls build/{linux,uboot,busybox}/Makefile
```

Параметр `--strip-components=1` убирает первый каталог из архива. Например, вместо `build/linux/linux-7.3.11/Makefile` получаем `build/linux/Makefile`. Последняя команда должна показать три Makefile.

![Распаковка архивов](images/06-unzip-archives.png)

> Если архивы уже распакованы и все три Makefile на месте, скачивание и распаковку пропускаем. Дальше каждый проект собираем в своём каталоге.

## Сборка U-Boot

Когда QEMU запустит плату, первой из наших программ начнёт выполняться U-Boot. От него требуется найти карту, прочитать три файла из каталога `/boot` и передать управление ядру.

### Выбор конфигурации платы

Переходим в каталог загрузчика и загружаем настройки для Versatile Express с Cortex-A9.

```bash
cd "$LAB/build/uboot"
make vexpress_ca9x4_defconfig
grep '^CONFIG_BOOTCOMMAND=' .config
cat "$LAB/src/boot.cmd"
```

Команда `make vexpress_ca9x4_defconfig` создаст файл `.config`. В нём нас интересует `CONFIG_BOOTCOMMAND`. По умолчанию в выбранной версии U-Boot там указано `run distro_bootcmd; run bootflash`.

![Uboot создание конфига](images/07-build-uboot.png)

У нас заранее известно расположение всех файлов, поэтому пропишем свой порядок загрузки. В [src/boot.cmd](src/boot.cmd) я вынес команды, которые потом можно будет выполнить вручную.

| Файл на SD-карте | Куда загружаем в память | Что в нём находится |
| --- | --- | --- |
| `/boot/zImage` | `0x62000000` | Сжатое ядро Linux |
| `/boot/vexpress-v2p-ca9.dtb` | `0x64000000` | Описание платы и её устройств |
| `/boot/initramfs.cpio.gz` | `0x65000000` | Временная файловая система с программой `/init` |

Файлов на карте пока нет. При сборке загрузчика достаточно указать, где их искать. Адреса в таблице относятся к оперативной памяти эмулируемой платы.

### Настройка автоматической загрузки

Всё ещё находимся в `build/uboot`. Объединяем строки `boot.cmd` в одну команду и заменяем значение `CONFIG_BOOTCOMMAND` в `.config`.

```bash
cmd=$(awk 'NF {printf "%s%s", sep, $0; sep=" && "}' "$LAB/src/boot.cmd")
sed -i '/^CONFIG_BOOTCOMMAND=/d' .config
printf 'CONFIG_BOOTCOMMAND="%s"\n' "$cmd" >> .config
scripts/config --disable ENV_IS_IN_FLASH --enable ENV_IS_NOWHERE \
    --disable TOOLS_MKEFICAPSULE
make olddefconfig
grep '^CONFIG_BOOTCOMMAND=' .config
```

![Uboot создание конфига](images/08-uboot-cfg.png)

Разберём, что здесь произошло.

1. `awk` соединил команды через `&&`. Если U-Boot не сможет загрузить файл, выполнение остановится на этой строке.
2. `sed` удалил старое значение `CONFIG_BOOTCOMMAND`, а `printf` добавил новое.
3. Через `scripts/config` отключили хранение окружения во флеш-памяти и сборку утилиты создания капсул обновления UEFI. Для запуска с SD-карты эта утилита не нужна.
4. `make olddefconfig` дополнил конфигурацию значениями по умолчанию.

В выводе последней команды проверяем, что строка начинается с `setenv bootargs` и заканчивается вызовом `bootz`. Внутри должно остаться буквальное выражение `${filesize}`. Его значение станет известно только тогда, когда U-Boot прочитает архив.

### Сборка и проверка загрузчика

```bash
make -j"$JOBS"
cd "$LAB"
install -m 644 build/uboot/u-boot out/u-boot
grep -E 'CONFIG_(CMD_BOOTZ|CMD_EXT4|CMD_MMC)=' build/uboot/.config
readelf -h out/u-boot | grep -E 'Machine|Entry point'
```

![Uboot сборка и проверка](images/09-test-uboot.png)

Три параметра `CONFIG_CMD_BOOTZ`, `CONFIG_CMD_EXT4` и `CONFIG_CMD_MMC` должны иметь значение `y`. В выводе `readelf` смотрим на две строки.

```text
Machine:                           ARM
Entry point address:               0x60800000
```

Сохраняем именно `u-boot` в формате ELF. В его заголовке есть адрес первой инструкции. В дальнейшем QEMU использует его для запуска загрузчика. В репозитории эти действия автоматизированы в [src/uboot.sh](src/uboot.sh).

## Сборка BusyBox

Нам понадобятся оболочка `sh`, команды `mount`, `ls`, `cat` и программа `init`. BusyBox позволяет собрать их в один исполняемый файл. В зависимости от имени, с которым он был запущен, будет выполнена нужная команда.

### Статическая линковка

```bash
cd "$LAB/build/busybox"
make defconfig
sed -i 's/^# CONFIG_STATIC is not set$/CONFIG_STATIC=y/' .config
sed -i 's/^CONFIG_TC=y$/# CONFIG_TC is not set/' .config
make oldconfig </dev/null
grep -E '^CONFIG_(STATIC|ASH|INIT|MOUNT|SWITCH_ROOT)=y' .config
```

После `make defconfig` включаем `CONFIG_STATIC`. Благодаря этому на этапе запуска `/init` не придётся искать динамический загрузчик и библиотеки внутри ещё почти пустой файловой системы. Утилиту управления сетевым трафиком `tc` отключаем, в этой работе она не используется.

Последняя команда должна вывести пять строк со значением `y`. Особенно важны `CONFIG_ASH` для оболочки, `CONFIG_INIT` для запуска основной системы и `CONFIG_SWITCH_ROOT` для перехода на SD-карту.

Получаем такой результат: 

![Busybox сборка](images/10-busybox-cfg.png)

### Установка в отдельный каталог

```bash
make -j"$JOBS"
make CONFIG_PREFIX="$PWD/_install" install
cd "$LAB"
file build/busybox/busybox
ls -l build/busybox/_install/{bin/sh,sbin/init,sbin/switch_root}
```

`CONFIG_PREFIX` задаёт каталог установки. Указываем `_install` внутри исходников BusyBox, чтобы все файлы будущей системы остались в проекте. Команду `make install` выполняем без `sudo`.

![Проверка команд U-Boot, архитектуры загрузчика и статической сборки BusyBox](images/11-arm.png)

Посмотрим на ссылки. Например, `_install/sbin/init` указывает на `../bin/busybox`. При копировании в rootfs их важно сохранить, поэтому дальше будем использовать `cp -a`.

Один и тот же BusyBox пригодится дважды. В initramfs положим сам бинарный файл и несколько ссылок. В основную файловую систему скопируем весь каталог `_install`. Команды сборки собраны в [src/busybox.sh](src/busybox.sh).

## Сборка ядра Linux

### Конфигурация ядра

У Linux и U-Boot разные названия конфигураций для одной платы. Для загрузчика использовали `vexpress_ca9x4_defconfig`, а для ядра выбираем `vexpress_defconfig`.

```bash
cd "$LAB/build/linux"
make vexpress_defconfig
scripts/config --enable BLK_DEV_INITRD --enable RD_GZIP --enable DEVTMPFS \
    --enable MMC --enable MMC_BLOCK --enable MMC_ARMMMCI --enable EXT4_FS \
    --enable SERIAL_AMBA_PL011_CONSOLE --enable IKCONFIG_PROC \
    --disable DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT --enable DEBUG_INFO_NONE \
    --disable DRM --disable FB --disable SOUND --disable USB_SUPPORT \
    --disable NET --disable MTD --disable SCSI --disable ATA --disable MODULES
make olddefconfig
```

Получаем такой вывод после выполнения:

![Подготовка конфига ядра](images/12-kernel-cfg.png)

За основу берём настройки платы, затем через `scripts/config` меняем отдельные параметры. Для этой лабораторной достаточно последовательной консоли. Чтобы уменьшить объём сборки, отключаем в том числе графику, звук, сеть и загрузку модулей.

Проверим, что осталось включено после обработки зависимостей.

```bash
for opt in ARCH_VEXPRESS BLK_DEV_INITRD RD_GZIP DEVTMPFS MMC MMC_BLOCK \
           MMC_ARMMMCI EXT4_FS SERIAL_AMBA_PL011_CONSOLE IKCONFIG_PROC; do
    grep -x "CONFIG_${opt}=y" .config || echo "Проверить CONFIG_$opt"
done
```

![Проверка конфига ядра](images/13-kernel-check.png)

Если всё настроено правильно, получим десять строк `CONFIG_…=y`. Если появилась строка `Проверить`, разбираемся с указанной опцией до запуска компиляции.

| Параметр | За что отвечает |
| --- | --- |
| `ARCH_VEXPRESS` | Поддержка семейства плат Versatile Express |
| `SERIAL_AMBA_PL011_CONSOLE` | Вывод сообщений ядра через последовательный порт `ttyAMA0` |
| `BLK_DEV_INITRD`, `RD_GZIP` | Поддержка внешнего архива initramfs, сжатого gzip |
| `DEVTMPFS` | Создание файлов устройств в `/dev` |
| `MMC`, `MMC_BLOCK`, `MMC_ARMMMCI` | Поддержка подсистемы MMC, блочного устройства и контроллера PL181 |
| `EXT4_FS` | Чтение и запись файловой системы на SD-карте |
| `IKCONFIG_PROC` | Доступ к конфигурации работающего ядра через `/proc/config.gz` |

Почему у драйвера карты и ext4 должно быть именно `=y`? Представим, что драйвер собран как модуль и лежит на SD-карте. Чтобы прочитать его, сначала нужно получить доступ к этой же карте. В нашем initramfs модулей нет, поэтому оба драйвера включаем в само ядро.

### Компиляция

```bash
make -j"$JOBS" zImage arm/vexpress-v2p-ca9.dtb
cd "$LAB"
install -m 644 build/linux/arch/arm/boot/zImage out/
install -m 644 build/linux/arch/arm/boot/dts/arm/vexpress-v2p-ca9.dtb out/
ls -lh out/ build/linux/usr/gen_init_cpio
```

Это самый долгий этап работы. В конце сборки появится сообщение `Kernel: arch/arm/boot/zImage is ready`. Проверяем три результата.

- `out/zImage` — сжатый образ ядра.
- `out/vexpress-v2p-ca9.dtb` — скомпилированное дерево устройств (Device Tree).
- `build/linux/usr/gen_init_cpio` — утилита, которой чуть позже соберём архив initramfs. Она выполняется на машине сборки.

Результат сборки ядра должен получиться примерно таким:

![Сборка ядра](images/14-kernel-build.png)

Если сборку прервали, возвращаемся в `build/linux` и повторяем команду `make -j"$JOBS" zImage arm/vexpress-v2p-ca9.dtb`. Заново создавать `.config` не требуется.

### Подготовка описания платы

В дереве устройств этой платы описаны четыре процессорных ядра. Для работы я запускаю QEMU с одним ядром (`-smp 1`). Проверим, какие узлы есть в DTB, и приведём **копию в `out`** в соответствие с параметрами запуска.

```bash
dtb=out/vexpress-v2p-ca9.dtb
fdtget -l "$dtb" /cpus
fdtget -t x "$dtb" /pmu interrupts
fdtput -r "$dtb" /cpus/cpu@1 /cpus/cpu@2 /cpus/cpu@3
fdtput -t x "$dtb" /pmu interrupt-affinity "$(fdtget -t x "$dtb" /cpus/cpu@0 phandle)"
fdtput -t x "$dtb" /pmu interrupts 0 3c 4
fdtget -l "$dtb" /cpus
file out/zImage
fdtget "$dtb" / model
```

Первый вызов `fdtget -l` покажет `cpu@0`, `cpu@1`, `cpu@2` и `cpu@3`. После удаления лишних узлов должен остаться только `cpu@0`.

Кроме списка процессоров, в дереве есть узел `/pmu` со счётчиками производительности. В нём оставляем ссылку на первый процессор и первую тройку чисел из исходного списка прерываний — `0 3c 4`. Эти значения относятся к выбранному DTB.

![Параметры ядра, тип файла zImage и модель V2P-CA9](images/15-kernel.png)

> Если повторяете этот шаг, сначала заново скопируйте DTB из `build/linux/arch/arm/boot/dts/arm/`. При повторном удалении уже отсутствующих узлов `fdtput` выдаст ошибку.

## Создание initramfs

Чтобы понять, зачем нужны две файловые системы, посмотрим, что доступно сразу после запуска ядра. Загрузчик уже скопировал архив в память, и ядро может распаковать его без обращения к карте. А чтобы добраться до основной системы, ещё предстоит дождаться устройства `/dev/mmcblk0` и смонтировать его.

### Какие файлы положим в архив

```bash
cd "$LAB"
export SRC="$LAB/src"
export BUSYBOX="$LAB/build/busybox/_install/bin/busybox"
ls -l "$BUSYBOX" build/linux/usr/gen_init_cpio
cat src/initramfs/files
```

![Файлы для initramfs](images/16-kinitramfs-files.png)

Откроем [src/initramfs/files](src/initramfs/files). Это список файлов для утилиты `gen_init_cpio`. Например, следующие строки описывают консоль, BusyBox, ссылку на оболочку и скрипт запуска.

```text
nod /dev/console 0600 0 0 c 5 1
file /bin/busybox ${BUSYBOX} 0755 0 0
slink /bin/sh busybox 0777 0 0
file /init ${SRC}/initramfs/init 0755 0 0
```

Путь слева указывает, где файл окажется внутри архива. Для строк `file` следующий путь показывает, откуда его взять на компьютере. Поэтому перед сборкой мы экспортировали `SRC` и `BUSYBOX`. Далее идут права доступа, UID и GID владельца.

Устройство `/dev/console` описываем прямо в списке. Создавать его через `mknod` на Mac или Linux не требуется. Права `0755` у `/init` нужны для того, чтобы ядро могло его выполнить.

### Что делает скрипт init

Откроем [src/initramfs/init](src/initramfs/init).

```sh
cat src/initramfs/init
```

Первой строкой указан `#!/bin/sh`. Поэтому в архиве нужна ссылка `/bin/sh` на BusyBox. Дальше скрипт выполняет несколько действий.

1. Выводит свой PID. При нормальной загрузке увидим `[initramfs] /init started, PID=1`.
2. Монтирует `devtmpfs` в `/dev`, `proc` в `/proc` и `sysfs` в `/sys`. Теперь можно прочитать параметры запуска и проверить наличие устройства.
3. Находит аргумент `root=` в `/proc/cmdline`. У нас он равен `/dev/mmcblk0`.
4. Ждёт появления блочного устройства до 15 секунд и монтирует ext4 в `/newroot`.
5. Проверяет наличие `/newroot/sbin/init`, переносит служебные файловые системы и выполняет `switch_root`.

Сам скрипт в терминале сборки не запускаем. Его будет выполнять ядро внутри QEMU. К последним двум действиям вернёмся при разборе вывода загрузки.

### Упаковка архива

```bash
build/linux/usr/gen_init_cpio src/initramfs/files > build/initramfs.cpio
gzip -n -c build/initramfs.cpio > out/initramfs.cpio.gz
gzip -t out/initramfs.cpio.gz
gzip -dc out/initramfs.cpio.gz | cpio -it
```

Первая команда формирует архив CPIO в формате `newc`, вторая сжимает его. Команда `gzip -t` при успешной проверке ничего не выводит. Последней командой смотрим содержимое архива без распаковки на диск.

![Список файлов внутри initramfs](images/17-initramfs.png)

Проверяем наличие `init` в корне архива, `bin/busybox`, `bin/sh`, `bin/switch_root`, `dev/console` и каталога `newroot`. Каталог пока пустой. В него во время загрузки будет смонтирована карта.

## Создание rootfs

Теперь подготовим основную файловую систему. Сначала соберём её как обычный каталог `build/rootfs`. Так мы сможем проверить все файлы до записи на карту.

### Копирование программ и создание каталогов

```bash
cd "$LAB"
root="$LAB/build/rootfs"
mkdir -p "$root"
cp -a build/busybox/_install/. "$root/"
rm -f "$root/linuxrc"
cp -a src/rootfs/. "$root/"
chmod 755 "$root/etc/init.d/rcS"
mkdir -p "$root"/{boot,dev,proc,sys,root,tmp}
chmod 1777 "$root/tmp"
ls -l "$root/sbin/init" "$root/etc/init.d/rcS"
cat "$root/etc/inittab"
```

Получится примерно такой результат: 

![Подготовка для rootfs](images/18-prep-rootfs.png)

Обратите внимание на точку в конце `_install/.`. Копируем **содержимое** каталога. В результате оболочка должна лежать в `build/rootfs/bin/sh`. Если получился путь `build/rootfs/_install/bin/sh`, при загрузке система не найдёт оболочку.

Ссылку `linuxrc`, которую создал BusyBox, удаляем. В нашей схеме сначала запускается `/init` из архива, затем `/sbin/init` с карты.

| Каталог | Для чего его создаём |
| --- | --- |
| `/boot` | Здесь U-Boot будет искать три файла для загрузки Linux |
| `/dev`, `/proc`, `/sys` | Сюда перенесём уже смонтированные в initramfs файловые системы |
| `/root` | Домашний каталог, в котором откроется терминал |
| `/tmp` | Временные файлы. Бит `1` в правах `1777` ограничивает удаление чужих файлов |

### Что запустится после смены корня

В [src/rootfs/etc/inittab](src/rootfs/etc/inittab) описано, что должен делать BusyBox init.

```text
::sysinit:/etc/init.d/rcS
ttyAMA0::respawn:-/bin/sh
::shutdown:/bin/sync
::shutdown:/bin/mount -o remount,ro /
```

Сначала выполняется [rcS](src/rootfs/etc/init.d/rcS). Посмотрим его содержимое и настройки оболочки.

```sh
cat "$root/etc/init.d/rcS"
cat "$root/etc/profile"
```

Скрипт `rcS` задаёт имя машины `vexpress-a9`, выводит PID своего родительского процесса и находит в `/proc/mounts` строку для `/`. Эти сообщения помогут определить момент, когда мы уже работаем с основной файловой системой.

После этого BusyBox init запускает оболочку на `ttyAMA0`. Действие `respawn` означает, что при выходе из оболочки она будет запущена снова. Поэтому команда `exit` в гостевой системе вернёт нас в новую оболочку. Чтобы завершить работу виртуальной машины, ниже воспользуемся `reboot`.

### Копирование файлов в boot

```bash
cp out/zImage out/vexpress-v2p-ca9.dtb out/initramfs.cpio.gz "$root/boot/"
ls -lh "$root/boot/"
```

В этом каталоге должны быть ровно три файла. Загрузчик `out/u-boot` оставляем снаружи, его QEMU запустит первым. Остальные файлы загрузчик прочитает с карты самостоятельно.

## Подготовка SD-карты

Для платы `vexpress-a9` в качестве накопителя используем виртуальную SD-карту. На компьютере это обычный файл `out/sd.img` размером 128 МиБ.

> Следующие команды создают новую файловую систему. Если уже запускали лабораторную и на карте есть нужные данные, сначала остановите QEMU и сохраните копию `out/sd.img`. В качестве последнего аргумента `mkfs.ext4` оставляем путь к файлу образа.

```bash
truncate -s 128M out/sd.img
mkfs.ext4 -F -L rootfs \
    -O ^64bit,^metadata_csum,^metadata_csum_seed,^orphan_file \
    -d "$root" out/sd.img
```

![Подготовка SD карты](images/19-prep-sd.png)

- `truncate -s 128M` задаёт размер карты.
- `mkfs.ext4` создаёт ext4, а `-L rootfs` задаёт метку тома.
- Через `-O` отключаем несколько возможностей ext4 для совместимости с загрузчиком.
- `-d "$root"` копирует в файловую систему содержимое `build/rootfs`. Монтировать образ через loop-устройство для этого не требуется.

Пока QEMU не запущен, проверим сам образ с помощью `debugfs`. Даже если все файлы в `build/rootfs` на месте, полезно убедиться, что они попали на карту.

```bash
debugfs -R 'ls -l /boot' out/sd.img
debugfs -R 'cat /etc/inittab' out/sd.img
debugfs -R 'stat /sbin/init' out/sd.img
```

![Файлы из каталога boot и содержимое inittab на SD-карте](images/20-card.png)

В первом выводе сверяем имена с `src/boot.cmd`. Во втором видим настройки запуска оболочки. В последнем ищем `Fast link dest: "../bin/busybox"`.

Мы создали ext4 сразу на всей карте. Таблицы разделов у неё нет. Запомним, как обозначается одна и та же карта на разных этапах.

| Где смотрим | Как обращаемся к карте |
| --- | --- |
| В терминале сборки | `out/sd.img` |
| В консоли U-Boot | `mmc 0:0` |
| В Linux внутри QEMU | `/dev/mmcblk0` |

Устройства `/dev/mmcblk0p1` в нашем случае нет. Оно соответствовало бы первому разделу карты.

## Запуск QEMU

Сейчас у нас готовы и загрузчик, и карта. Проверяем, что в `out` находятся `u-boot`, `zImage`, `vexpress-v2p-ca9.dtb`, `initramfs.cpio.gz` и `sd.img`.

```sh
ls -lh "$LAB/out"
```

> При первом запуске **сразу нажимаем пробел**, когда увидим `Hit any key to stop autoboot`. На это есть около двух секунд. Так мы попадём в консоль U-Boot и сможем выполнить загрузку по шагам.

```bash
cd "$LAB"
qemu-system-arm -M vexpress-a9 -cpu cortex-a9 -m 1G -smp 1 \
    -kernel out/u-boot -drive if=sd,format=raw,file=out/sd.img \
    -nographic -nic user,restrict=on -audio none -no-reboot
```

![Старт QEMU](images/21-qemu-start.png)

В дальнейшем ту же команду можно выполнить через `make run`. Она вынесена в [src/run.sh](src/run.sh). Одновременно запускать оба варианта не нужно, они используют один файл карты.

| Аргумент | Что задаём |
| --- | --- |
| `-M vexpress-a9 -cpu cortex-a9` | Модель платы и процессора |
| `-m 1G -smp 1` | 1 ГиБ оперативной памяти и одно процессорное ядро |
| `-kernel out/u-boot` | Первую программу, которой QEMU передаст управление |
| `-drive if=sd,format=raw,file=out/sd.img` | Подключаем файл образа как SD-карту |
| `-nographic` | Работаем через последовательный порт в текущем терминале |
| `-nic user,restrict=on -audio none` | Ограничиваем сетевой доступ и отключаем вывод звука |
| `-no-reboot` | При перезагрузке гостевой системы завершаем QEMU |

Особенно важен параметр `-kernel`. Несмотря на название, здесь мы указываем ELF-файл **U-Boot**. Если передать `zImage` напрямую, мы пропустим первый этап работы. В нашей команде QEMU даже не указаны пути к DTB и initramfs. Их должен найти загрузчик.

Если не успели остановить автозагрузку, дождитесь приглашения `vexpress-a9:/root #`, введите `reboot`, а затем снова выполните `make run` и нажмите пробел.

## Загрузка системы

### Чтение файлов с карты в U-Boot

Когда увидим приглашение `=>`, мы уже внутри U-Boot. Теперь вводим команды загрузчика. Само приглашение `=>` копировать не нужно.

```text
ext4ls mmc 0:0 /boot
```

![Остановка автозагрузки и просмотр каталога boot из U-Boot](images/22-uboot.png)

Первая цифра `0` обозначает устройство MMC с номером 0. Вторая указывает, что файловая система занимает всё устройство. В списке видны те же файлы, которые мы проверяли через `debugfs`.

Теперь передадим ядру параметры загрузки и выберем карту.

```text
setenv bootargs console=ttyAMA0,38400 rdinit=/init root=/dev/mmcblk0 rw
mmc dev 0
```

| Параметр | Как его используем |
| --- | --- |
| `console=ttyAMA0,38400` | Направляем сообщения ядра в последовательную консоль |
| `rdinit=/init` | Указываем первый исполняемый файл внутри initramfs |
| `root=/dev/mmcblk0` | Задаём устройство, которое наш скрипт прочитает из `/proc/cmdline` |
| `rw` | Указываем режим чтения и записи. Скрипт `/init` также явно передаёт `-o rw` команде `mount` |

Поочерёдно загружаем файлы в память. После каждой команды ждём сообщения `bytes read` и возвращения приглашения `=>`.

```text
ext4load mmc 0:0 0x62000000 /boot/zImage
ext4load mmc 0:0 0x64000000 /boot/vexpress-v2p-ca9.dtb
ext4load mmc 0:0 0x65000000 /boot/initramfs.cpio.gz
printenv filesize
```

![Загрузка трёх файлов в память и проверка размера initramfs](images/23-load.png)

Здесь важно, в каком порядке читаются файлы. После каждого `ext4load` U-Boot записывает размер **последнего загруженного файла** в переменную `filesize`. Команде запуска ядра понадобится размер архива, поэтому читаем initramfs последним.

На скриншоте архив занимает `1041184` байта. Команда `printenv filesize` вывела `fe320`. Это одно и то же число в десятичной и шестнадцатеричной записи. После своей сборки размер может отличаться. Подставлять число со скриншота вручную не нужно.

### Запуск ядра

Всё ещё в консоли U-Boot. Выполняем последнюю команду.

```text
bootz 0x62000000 0x65000000:${filesize} 0x64000000
```

В первом аргументе передаём адрес ядра. Во втором через двоеточие задаём адрес и размер initramfs. Последним передаём адрес DTB.

![Переход от команды bootz к первым сообщениям ядра Linux](images/24-bootz.png)

Строку `Starting kernel ...` выводит U-Boot. Дальше уже видим сообщения ядра. По ним проверяем версию Linux, архитектуру процессора и модель платы `V2P-CA9`.

<details>
<summary>Как выполнить те же действия автоматически</summary>

Все команды от `setenv` до `bootz` мы записали в `CONFIG_BOOTCOMMAND` при сборке U-Boot. При следующем запуске можно просто дождаться окончания обратного отсчёта. Если уже остановились в консоли `=>`, достаточно выполнить одну команду.

```text
run bootcmd
```

</details>

### Переход из initramfs в rootfs

После запуска ядра ничего не вводим. В журнале появляются строки `Unpacking initramfs...` и `Run /init as init process`. Теперь начинает выполняться скрипт, который мы добавили в архив.

![Запуск init с PID 1 и смена точки монтирования SD-карты](images/25-switch.png)

Разберём этот фрагмент загрузки. Удобнее всего следить за тем, где смонтирована карта.

| Сообщение | Что произошло |
| --- | --- |
| `[initramfs] /init started, PID=1` | Ядро запустило скрипт из распакованного архива |
| `/dev/mmcblk0 /newroot ext4 rw,...` | Карта уже доступна, но текущий корень всё ещё находится в памяти |
| `[initramfs] switch_root /newroot /sbin/init` | Скрипт готов передать управление основной системе |
| `[rootfs] /etc/init.d/rcS started by PID 1` | BusyBox init с карты прочитал `inittab` и запустил `rcS` |
| `/dev/mmcblk0 / ext4 rw,...` | Та же карта теперь смонтирована в `/` |

Вот фрагмент [скрипта ранней загрузки](src/initramfs/init), который выполняет переход. **Это часть файла, вручную вводить её не нужно.**

```sh
for dir in proc sys dev; do
    mount --move "/$dir" "/newroot/$dir" || rescue "Cannot move /$dir"
done
exec switch_root /newroot /sbin/init
```

Сначала переносим точки монтирования служебных файловых систем. Иначе после смены корня в каталогах `/proc`, `/sys` и `/dev` мы увидели бы пустые каталоги, созданные при подготовке rootfs.

`exec` заменяет текущую программу с сохранением PID 1. Утилита `switch_root` делает `/newroot` новым корнем и запускает в нём `/sbin/init`. Путь, который раньше выглядел как `/newroot/etc/inittab`, теперь доступен как `/etc/inittab`.

Это и есть переход между двумя файловыми системами, который требуется показать в работе.

## Проверка результата

### В какой системе мы находимся

После загрузки появится приглашение `vexpress-a9:/root #`. Следующие команды выполняем **внутри гостевой системы**.

```bash
uname -a
cat /proc/cmdline
cat /proc/mounts
head -1 /proc/1/status
ls /boot
test ! -e /init && echo "old /init is gone"
```

![Проверка версии Linux, параметров запуска, точки монтирования и PID 1](images/26-root.png)

В выводе `uname -a` получили Linux 7.3.11 и архитектуру `armv7l`. Параметры из `/proc/cmdline` совпадают с теми, которые передали через `setenv bootargs`.

Главная проверка — строка из `/proc/mounts`.

```text
/dev/mmcblk0 / ext4 rw,relatime 0 0
```

Второе поле равно `/`. Значит, мы уже работаем с файловой системой на карте. Одного приглашения оболочки для такого вывода было бы недостаточно. При ошибке монтирования наш `/init` тоже может открыть оболочку, но она останется в initramfs.

В `/proc/1/status` видим имя `init`. В `/boot` по-прежнему лежат три файла, которые U-Boot загрузил в начале работы. А раннего `/init` в корне больше нет.

### Сохранятся ли данные после выключения

Проверим запись в основную файловую систему. Создадим файл в домашнем каталоге и сбросим изменения на карту.

```sh
echo "vexpress-a9" > /root/lab.txt
sync
cat /root/lab.txt
```

![Создание и чтение файла в первом запуске](images/27-write.png)

Завершаем работу гостевой системы.

```sh
reboot
```

Благодаря параметру `-no-reboot` QEMU закроется. Мы вернёмся в терминал Linux или в оболочку контейнера на Mac. Теперь запускаем QEMU повторно **с той же картой**. Ничего пересобирать и форматировать не нужно.

```sh
cd "$LAB"
make run
```

В этот раз пропускаем обратный отсчёт U-Boot. Когда снова появится `vexpress-a9:/root #`, читаем файл.

```sh
cat /root/lab.txt
grep ' / ' /proc/mounts
```

![После повторного запуска содержимое файла осталось на карте](images/28-read.png)

Получили `vexpress-a9`. На втором запуске мы заново распаковали initramfs, но файл остался на месте, поскольку при первом запуске записали его на SD-карту.

Снова вводим `reboot` и ждём завершения QEMU.

### Автоматическая проверка

Чтобы не повторять всю проверку вручную после каждого изменения, я добавил [src/check.py](src/check.py). Запускаем из корня проекта в среде сборки.

```sh
make check
```

Скрипт копирует `out/sd.img` во временный каталог, дважды запускает QEMU и проверяет порядок сообщений в консоли. В первый раз записывает результат `uname -m` в `/root/arch`. Во второй раз читает файл и сравнивает его содержимое с `armv7l`. Исходная карта при этой проверке остаётся без изменений.

![Результат автоматической проверки двух загрузок](images/29-check.png)

## Повторная сборка и запуск

### Если изменили один из файлов

Например, поменяли сообщение в `src/initramfs/init`, а при запуске видим старый текст. Причина в том, что U-Boot читает архив из `/boot` на виртуальной карте. После правки скрипта нужно заново упаковать архив и записать его на карту.

Ниже приведены команды для уже подготовленной среды. Возвращаемся в корень проекта, проверяем переменные из [начала работы](#проверка-инструментов) и выполняем только нужную строку.

| Что изменили | Команда из корня проекта |
| --- | --- |
| `src/boot.cmd` | `(cd build/uboot && sh ../../src/uboot.sh ../../src/boot.cmd)`, затем `cp build/uboot/u-boot out/u-boot` |
| `src/initramfs/` или `src/rootfs/` | `sh src/images.sh` |
| Настройки в `src/kernel.sh` | `(cd build/linux && sh ../../src/kernel.sh)`, затем `sh src/images.sh` |
| Настройки в `src/busybox.sh` | `(cd build/busybox && sh ../../src/busybox.sh)`, затем `sh src/images.sh` |
| Параметры запуска в `src/run.sh` | `make run` |

> [src/images.sh](src/images.sh) пересоздаёт `build/rootfs` и `out/sd.img`. Перед запуском остановите QEMU и сохраните нужные данные. Если меняли `.config` вручную, учитывайте, что скрипты сборки начинают с загрузки стандартной конфигурации.

### Как забрать файлы из контейнера на Mac

Открываем ещё одно окно терминала **на Mac** в каталоге проекта. Команда ниже копирует готовые файлы в отдельную папку на компьютере. Если такая папка уже существует, выбираем другое имя.

```sh
docker cp vexpress-lab:/lab/out ./lab-output
ls -lh ./lab-output
```

В следующий раз для продолжения ручной работы запускаем сохранённый контейнер командой `docker start -ai vexpress-lab`. После входа заново задаём переменные `LAB`, `ARCH`, `CROSS_COMPILE` и `JOBS`.

### Как собрать всё одной командой

Если все этапы уже разобрали, можно воспользоваться полным [Dockerfile](Dockerfile). Эти команды выполняются на компьютере с Docker из каталога проекта. Они собирают отдельный образ и не используют файлы ручной сборки из контейнера `vexpress-lab`.

```sh
make docker-build
make docker-run
```

| Команда | Что произойдёт |
| --- | --- |
| `make docker-build JOBS=2` | Соберётся образ с ограничением в две параллельные задачи |
| `make docker-run` | Запустится QEMU в новом временном контейнере |
| `make docker-shell` | Откроется Bash внутри собранного образа |
| `make docker-check` | Выполнится автоматическая проверка двух загрузок |
| `make docker-export` | Готовые файлы скопируются в `out/` на компьютере с заменой одноимённых файлов |

Обратите внимание, что `make docker-run` удаляет контейнер после выхода. Для проверки сохранения файла вручную используем один и тот же контейнер. Например, открываем `make docker-shell` и дважды выполняем `sh src/run.sh`, завершая каждую загрузку командой `reboot`.

## Возможные ошибки

| На каком этапе остановились | Что проверить |
| --- | --- |
| Docker сообщает, что имя `vexpress-lab` занято | Выполнить `docker ps -a`. Для остановленного контейнера использовать `docker start -ai vexpress-lab`, для запущенного — `docker exec -it vexpress-lab bash`. |
| `arm-linux-gnueabihf-gcc: command not found` | На Mac проверить, что команда выполняется внутри контейнера. На Linux проверить пакет `gcc-arm-linux-gnueabihf` и значение `CROSS_COMPILE`. |
| При сборке компилятор завершился с `Killed` | Проверить доступную память, уменьшить число задач через `export JOBS=2` и повторить команду `make` в каталоге компонента. |
| `Failed to get "write" lock` | Убедиться, что первый процесс QEMU завершён. Одна карта не должна быть открыта двумя работающими экземплярами на запись. |
| В консоли видно только `=>` | Это U-Boot. Выполнить `ext4ls mmc 0:0 /boot`, затем `run bootcmd`. |
| `Failed to load '/boot/zImage'` | Сверить имена файлов в `/boot` с `src/boot.cmd`. Убедиться, что QEMU использует нужный `sd.img`. |
| `No block device /dev/mmcblk0` | В аварийной оболочке выполнить `busybox cat /proc/cmdline` и `busybox ls /dev/mmc*`. Проверить параметры MMC в конфигурации ядра. |
| `Cannot mount` или `Missing /sbin/init` | Проверить тип файловой системы и выполнить в среде сборки `debugfs -R 'stat /sbin/init' out/sd.img`. Ссылка должна вести на `../bin/busybox`. |
| После `exit` снова появляется оболочка | Так работает `respawn` из `inittab`. Для штатного завершения в основной системе выполнить `reboot`. Если QEMU завис, нажать **Ctrl+A**, отпустить, затем **X**. |