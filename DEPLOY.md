# Deploying to the GX and rolling back

**[English](#english) · [Українська](#українська)**

---

## English

### What the deployment changes on the GX (complete list)

| What | Where | Survives a firmware update |
|---|---|---|
| the page | `/data/www/monitor/index.html` | yes (`/data`) |
| the previous page version | `/data/www/monitor/index.prev.html` | yes |
| the installer | `/data/www/install-monitor.sh` | yes |
| a symlink | `/var/www/venus/monitor → /data/www/monitor` | no, rc.local restores it |
| one line | `/data/rc.local`: `/data/www/install-monitor.sh >/dev/null 2>&1 &` | yes |

Nothing else changes: not the MultiPlus or VE.Bus settings, not the nginx config, not any service. Nothing is restarted.
The root partition is opened for writing only while the symlink is created and goes straight back to read-only.

### Why the inverter is safe

- **The installer** only deals with files (see the table). It sends no commands to the MultiPlus.
- **The page** only reads data. It writes to the GX **only when you press a button**; there are no automatic writes.
  It writes just two settings, the same ones the Remote Console has:
  - input: `vebus/<N>/Ac/ActiveIn/CurrentLimit`, 1 to 50 A;
  - charge: `settings/0/Settings/SystemSetup/MaxChargeCurrent` (the DVCC limit), 0 to 500 A or −1 ("no limit").
- The MultiPlus and the GX enforce their own device limits: a value above what is allowed is cut down
  ("GX set … instead of the requested value"). DVCC can only **lower** the charge current: it cannot raise it above
  the BMS or charger limit.
- The worst a wrong value can do:
  - charging slows down or stops (0 A now asks for confirmation);
  - with an input current set too low, the house is partly powered from the battery (PowerAssist);
  - with an input current above the rating of the breaker on the grid input, that breaker may trip.

  None of these values can damage the hardware.
- The input current is probably stored in the MultiPlus EEPROM, which lasts around 100,000 writes.
  Pressing buttons by hand (dozens of times a day) will not wear it out. **Do not automate** these buttons (Node-RED, loops).

### Before deploying (5 minutes, changes nothing)

1. **Write down the current values**: the input current (Remote Console → the MultiPlus device → Input current limit)
   and the DVCC charge limit (Settings → DVCC → Limit charge current). Every rollback returns to these values.
2. Write down the firmware version (Settings → Firmware).
3. **Check the page from a PC without installing anything**: open `victron-monitor.html?host=<GX-IP>`.
   You should see the SoC, the grid, the load and the "online" status. **Do not press** the limit buttons at this step.
   If the GX uses the *Secured* security profile (Venus OS 3.50+), plain MQTT on port 9001 is closed. That setup
   has not been tested, so making sure the page connects at this step matters even more.
4. Over SSH (`ssh root@<GX-IP>`; how to turn it on: [README → Enable SSH on the GX](README.md#enable-ssh-on-the-gx-once)),
   look at what is already there:
   ```sh
   cat /data/rc.local; ls -l /var/www/venus; df -h /data
   ```
   If `rc.local` already has an `exit` line, the installer warns you: a line after it does not run.
   In that case move our line above the `exit`.

### Deploy

The GX address and SSH login come from `config.local.json` (copy it from `config.local.example.json` once; it stays
on your computer, see [README → Deploy](README.md#deploy)):

```powershell
powershell -ExecutionPolicy Bypass -File .\deploy-to-gx.ps1
```

The output should end with `Done: http://<IP>/monitor/`.

### After deploying

- [ ] `http://<GX-IP>/monitor/` opens on a phone, the status is "GX … · online".
- [ ] The Remote Console and VRM work as before.
- [ ] Press one quick button to set a neighbouring value, then set the original value back.
      Both times you should see "✓ GX applied". Compare the value with the Remote Console.
- [ ] Reboot the GX (Settings → General → Reboot): the page should open again.
- [ ] Turn off *SSH on LAN* and set *Access level* back to *User*. This does not affect the page.
      If *Access level* asks for a password, the default one is `ZZZ` (three capital Latin Z, not the root password).

### Rollback plan

The levels go up in order. Go to the next level only if the previous one did not help.

#### Level 0. A wrong limit value

Set the values from step 1 back in the Remote Console (Input current limit, Settings → DVCC).
The page is not needed for this.

#### Level 1. The new page version misbehaves: go back to the previous one

On the GX (`ssh root@<GX-IP>`):

```sh
cp /data/www/monitor/index.prev.html /data/www/monitor/index.html
```

Or deploy any version from git without touching your working copy (`<commit>` is a hash from `git log --oneline`):

```powershell
git worktree add ..\vm-rollback <commit>
```

`config.local.json` is not in git: copy it next to the old script
(versions before `config.local.json` take `-Gx <GX-IP>` instead and ignore the file).

```powershell
Copy-Item .\config.local.json ..\vm-rollback\
```

```powershell
powershell -ExecutionPolicy Bypass -File ..\vm-rollback\deploy-to-gx.ps1
```

```powershell
git worktree remove ..\vm-rollback
```

#### Level 2. Remove everything

On the GX (`ssh root@<GX-IP>`):

```sh
mount -o remount,rw / ; rm -f /var/www/venus/monitor ; mount -o remount,ro /
sed -i '\#/data/www/install-monitor.sh#d' /data/rc.local
rm -r /data/www
```

Check: `ls -l /var/www/venus/monitor` (no such file), `cat /data/rc.local` (no such line).
If `rc.local` held only our line and `#!/bin/sh`, you can delete it: `rm /data/rc.local`.

#### Level 3. The GX web interface behaves oddly (unlikely)

1. Reboot the GX: Settings → General → Reboot.
2. Do level 2.
3. If that did not help, boot the previous firmware: Settings → Firmware → Stored backup firmware.
   The whole root partition is replaced and our symlink disappears. `/data` and the settings stay.

#### Small things

- After a firmware reinstall, ssh may complain that the host key has changed.
  Remove the old key: `ssh-keygen -R <GX-IP>`.
- If `deploy-to-gx.ps1` failed at the "Installing" step with "the web server does not serve /monitor/", the files are
  already in place. Open `http://<GX-IP>/monitor/` by hand. If the page does not open, do level 2.

### Smart plug bridge (optional)

Needed only for the Tuya plug cards ([README → Smart plugs](README.md#smart-plugs-tuya)). It is installed and removed
separately from the page, by `deploy-tuya-bridge.ps1`.

#### What it changes on the GX (complete list)

| What | Where | Survives a firmware update |
|---|---|---|
| the bridge, TinyTuya, pyaes | `/data/tuya-bridge/` | yes |
| its config: the `tuya` section of `config.local.json`, with the plug keys | `/data/tuya-bridge/config.json` (chmod 600) | yes |
| the previous bridge version | `/data/tuya-bridge.prev/` | yes |
| one line | `/data/rc.local`: `/data/tuya-bridge/run.sh >/dev/null 2>&1 &` | yes |
| log (RAM, 2 × 200 KB at most) | `/var/log/tuya-bridge.log`, `/var/log/tuya-bridge.err` | no, it does not need to |

Nothing else: no Victron setting, no service, no system file, no nginx config. The root partition is not touched.

#### Why it cannot harm the GX or the inverter

- It is a separate Python process. It does not connect to D-Bus or MQTT, so it cannot read or write any Victron value.
- It runs with `nice 10` (lower CPU priority than the Victron services) and a memory cap. Normally it uses ~20–30 MB
  of RAM and wakes up every 5 s per plug.
- If it crashes, the watchdog (`run.sh`) restarts it in 10 s; after 3 quick crashes in a row it waits 5 min.
- Opens one TCP port, 8765 (configurable: `tuya.port`).

#### Deploy

1. Fill in the `tuya` section of `config.local.json` (see `config.local.example.json`) and check it from your computer:
   `python tuya-bridge\tuya_bridge.py --check --config config.local.json`
   (read only; on error 904/914 it finds the right protocol version, see [README](README.md#smart-plugs-tuya)).
2. ```powershell
   powershell -ExecutionPolicy Bypass -File .\deploy-tuya-bridge.ps1
   ```
   The script reads the Python version on the GX, downloads TinyTuya for it on your computer, copies the bundle,
   **queries every plug once (read only)** and installs only if every plug answered. Otherwise nothing changes.
   The output should end with `Done: the bridge answers on http://<IP>:8765/api/status`.
3. Refresh `http://<GX-IP>/monitor/`: a card per plug appears in the tiles row.

#### After deploying

- [ ] The plug card shows the right state and power. Switch it off and on once and compare with the Smart Life app.
- [ ] Reboot the GX: the card should come back within a minute.
- [ ] Status on the GX: `/data/tuya-bridge/run.sh status`; one-off plug check: `/data/tuya-bridge/run.sh check`.

#### Rollback

- Previous bridge version: `deploy-tuya-bridge.ps1 -Rollback`, or on the GX `sh /data/tuya-bridge/install.sh rollback`.
- Remove the bridge completely: `deploy-tuya-bridge.ps1 -Remove`, or on the GX:
  ```sh
  sh /data/tuya-bridge/install.sh remove
  ```
  By hand, if even that is gone: `/data/tuya-bridge/run.sh stop`, then
  `sed -i '\#/data/tuya-bridge/run.sh#d' /data/rc.local` and `rm -r /data/tuya-bridge /data/tuya-bridge.prev`.
- The page does not need any change: without a bridge it simply shows no plug cards.

---

## Українська

### Що деплой змінює на GX (повний список)

| Що | Де | Переживає оновлення прошивки |
|---|---|---|
| сторінка | `/data/www/monitor/index.html` | так (`/data`) |
| попередня версія сторінки | `/data/www/monitor/index.prev.html` | так |
| інсталятор | `/data/www/install-monitor.sh` | так |
| симлінк | `/var/www/venus/monitor → /data/www/monitor` | ні, його відновлює rc.local |
| один рядок | `/data/rc.local`: `/data/www/install-monitor.sh >/dev/null 2>&1 &` | так |

Більше нічого не змінюється: ні налаштування MultiPlus і VE.Bus, ні конфіг nginx, ні служби. Нічого не перезапускається.
Кореневий розділ відкривається на запис лише на час створення симлінка й одразу повертається в read-only.

### Чому інвертор у безпеці

- **Інсталятор** працює лише з файлами (див. таблицю). Жодних команд для MultiPlus у ньому немає.
- **Сторінка** лише читає дані. У GX вона пише **тільки після натискання кнопки**, автоматичних записів немає.
  Пишуться лише два налаштування, ті самі, що є в Remote Console:
  - вхід: `vebus/<N>/Ac/ActiveIn/CurrentLimit`, від 1 до 50 А;
  - заряд: `settings/0/Settings/SystemSetup/MaxChargeCurrent` (ліміт DVCC), від 0 до 500 А або −1 («без ліміту»).
- Межі пристрою MultiPlus і GX тримають самі: значення, більше за допустиме, урізається
  («GX встановив … замість запитаного»). DVCC може лише **зменшити** струм заряду: вище за ліміт BMS
  чи зарядного пристрою він його не підніме.
- Найгірше, що може зробити неправильне значення:
  - заряд сповільниться або зупиниться (0 А тепер просить підтвердження);
  - за надто низького вхідного струму дім частково живиться від батареї (PowerAssist);
  - за вхідного струму, вищого за номінал автомата на вводі, цей автомат може вибити.

  Пошкодити залізо жодне з цих значень не може.
- Вхідний струм, імовірно, зберігається в EEPROM MultiPlus, а її ресурс — близько 100 000 записів.
  Натискання вручну (десятки на день) цей ресурс не вичерпають. **Не автоматизуйте** ці кнопки (Node-RED, цикли).

### До деплою (5 хвилин, нічого не змінює)

1. **Запишіть поточні значення**: вхідний струм (Remote Console → пристрій MultiPlus → Input current limit)
   і ліміт заряду DVCC (Settings → DVCC → Limit charge current). До цих значень повертаємося під час будь-якого відкату.
2. Запишіть версію прошивки (Settings → Firmware).
3. **Перевірте сторінку з ПК, нічого не встановлюючи**: відкрийте `victron-monitor.html?host=<IP-GX>`.
   Мають з'явитися SoC, мережа, навантаження, статус «онлайн». Кнопки лімітів на цьому кроці **не натискайте**.
   Якщо в GX профіль безпеки *Secured* (Venus OS 3.50+), звичайний MQTT на порту 9001 закритий. Цей варіант
   не тестувався, тож особливо важливо переконатися на цьому кроці, що сторінка підключається.
4. Через SSH (`ssh root@<IP-GX>`; як його увімкнути: [README → Увімкнути SSH на GX](README.md#увімкнути-ssh-на-gx-один-раз))
   подивіться, що вже є:
   ```sh
   cat /data/rc.local; ls -l /var/www/venus; df -h /data
   ```
   Якщо в `rc.local` уже є рядок `exit`, інсталятор попередить: рядок після нього не виконується.
   Тоді перенесіть наш рядок вище за `exit`.

### Деплой

Адреса GX і логін SSH беруться з `config.local.json` (один раз скопіюйте його з `config.local.example.json`; файл
лишається на вашому комп’ютері, див. [README → Деплой](README.md#деплой)):

```powershell
powershell -ExecutionPolicy Bypass -File .\deploy-to-gx.ps1
```

Наприкінці виводу має бути `Done: http://<IP>/monitor/`.

### Після деплою

- [ ] `http://<IP-GX>/monitor/` відкривається з телефона, статус «GX … · онлайн».
- [ ] Remote Console і VRM працюють, як і раніше.
- [ ] Натисніть одну швидку кнопку на сусіднє значення й одразу поверніть початкове.
      Обидва рази має з'явитися «✓ GX застосував». Звірте значення з Remote Console.
- [ ] Перезавантажте GX (Settings → General → Reboot): сторінка має відкритися знову.
- [ ] Вимкніть *SSH on LAN* і поверніть *Access level* на *User*. На роботу сторінки це не впливає.
      Якщо *Access level* питає пароль, стандартний — `ZZZ` (три великі латинські Z, не пароль root).

### План відкату

Рівні йдуть за зростанням. Наступний потрібен, лише якщо не допоміг попередній.

#### Рівень 0. Неправильне значення ліміту

Поверніть значення з кроку 1 через Remote Console (Input current limit, Settings → DVCC).
Сторінка для цього не потрібна.

#### Рівень 1. Нова версія сторінки працює погано: повернути попередню

На GX (`ssh root@<IP-GX>`):

```sh
cp /data/www/monitor/index.prev.html /data/www/monitor/index.html
```

Або задеплоїти будь-яку версію з git, не чіпаючи робочу копію (`<коміт>` — хеш із `git log --oneline`):

```powershell
git worktree add ..\vm-rollback <коміт>
```

`config.local.json` не зберігається в git: скопіюйте його поруч зі старим скриптом
(версії, старші за `config.local.json`, натомість приймають `-Gx <IP-GX>` і файл не читають).

```powershell
Copy-Item .\config.local.json ..\vm-rollback\
```

```powershell
powershell -ExecutionPolicy Bypass -File ..\vm-rollback\deploy-to-gx.ps1
```

```powershell
git worktree remove ..\vm-rollback
```

#### Рівень 2. Видалити все

На GX (`ssh root@<IP-GX>`):

```sh
mount -o remount,rw / ; rm -f /var/www/venus/monitor ; mount -o remount,ro /
sed -i '\#/data/www/install-monitor.sh#d' /data/rc.local
rm -r /data/www
```

Перевірка: `ls -l /var/www/venus/monitor` (файлу немає), `cat /data/rc.local` (рядка немає).
Якщо `rc.local` складався лише з нашого рядка й `#!/bin/sh`, його можна видалити: `rm /data/rc.local`.

#### Рівень 3. Вебінтерфейс GX поводиться дивно (малоймовірно)

1. Перезавантажте GX: Settings → General → Reboot.
2. Виконайте рівень 2.
3. Якщо не допомогло, завантажте попередню прошивку: Settings → Firmware → Stored backup firmware.
   Кореневий розділ заміниться цілком, наш симлінк зникне. `/data` і налаштування залишаться.

#### Дрібниці

- Після перевстановлення прошивки ssh може скаржитися, що ключ хоста змінився.
  Видаліть старий ключ: `ssh-keygen -R <IP-GX>`.
- Якщо `deploy-to-gx.ps1` впав на кроці «Installing» з повідомленням «the web server does not serve /monitor/», файли
  вже на місці. Відкрийте `http://<IP-GX>/monitor/` вручну. Якщо сторінка не відкривається, виконайте рівень 2.

### Міст розумних розеток (необов’язково)

Потрібен лише для карток розеток Tuya ([README → Розумні розетки](README.md#розумні-розетки-tuya)). Встановлюється
й видаляється окремо від сторінки, скриптом `deploy-tuya-bridge.ps1`.

#### Що він змінює на GX (повний список)

| Що | Де | Переживає оновлення прошивки |
|---|---|---|
| міст, TinyTuya, pyaes | `/data/tuya-bridge/` | так |
| його конфіг: розділ `tuya` з `config.local.json`, з ключами розеток | `/data/tuya-bridge/config.json` (chmod 600) | так |
| попередня версія моста | `/data/tuya-bridge.prev/` | так |
| один рядок | `/data/rc.local`: `/data/tuya-bridge/run.sh >/dev/null 2>&1 &` | так |
| журнал (в оперативній пам’яті, не більше 2 × 200 КБ) | `/var/log/tuya-bridge.log`, `/var/log/tuya-bridge.err` | ні, і не треба |

Більше нічого: жодних налаштувань Victron, сервісів, системних файлів чи конфігу nginx. Кореневий розділ не змінюється.

#### Чому він не може зашкодити GX чи інвертору

- Це окремий процес на Python. Він не підключається ні до D-Bus, ні до MQTT, тож не може ні прочитати, ні записати
  жодного значення Victron.
- Працює з `nice 10` (нижчий пріоритет процесора, ніж у сервісів Victron) і з обмеженням пам’яті. Зазвичай займає
  ~20–30 МБ оперативної пам’яті й прокидається раз на 5 с для кожної розетки.
- Якщо він упаде, сторож (`run.sh`) перезапустить його за 10 с; після 3 швидких падінь поспіль чекає 5 хв.
- Відкриває один TCP-порт, 8765 (змінюється в `tuya.port`).

#### Деплой

1. Заповніть розділ `tuya` у `config.local.json` (зразок — `config.local.example.json`) і перевірте його з комп’ютера:
   `python tuya-bridge\tuya_bridge.py --check --config config.local.json`
   (лише читання; при помилці 904/914 перевірка сама знайде потрібну версію протоколу, див. [README](README.md#розумні-розетки-tuya)).
2. ```powershell
   powershell -ExecutionPolicy Bypass -File .\deploy-tuya-bridge.ps1
   ```
   Скрипт дізнається версію Python на GX, завантажує під неї TinyTuya на вашому комп’ютері, копіює пакет,
   **один раз опитує кожну розетку (лише читання)** і встановлює міст, тільки якщо відповіли всі. Інакше нічого не змінюється.
   Наприкінці виводу має бути `Done: the bridge answers on http://<IP>:8765/api/status`.
3. Оновіть `http://<IP-GX>/monitor/`: у ряду плиток з’явиться картка для кожної розетки.

#### Після деплою

- [ ] Картка розетки показує правильний стан і потужність. Вимкніть і ввімкніть її один раз і звірте із застосунком Smart Life.
- [ ] Перезавантажте GX: картка має повернутися протягом хвилини.
- [ ] Стан на GX: `/data/tuya-bridge/run.sh status`; разова перевірка розеток: `/data/tuya-bridge/run.sh check`.

#### Відкат

- Попередня версія моста: `deploy-tuya-bridge.ps1 -Rollback` або на GX `sh /data/tuya-bridge/install.sh rollback`.
- Видалити міст повністю: `deploy-tuya-bridge.ps1 -Remove` або на GX:
  ```sh
  sh /data/tuya-bridge/install.sh remove
  ```
  Вручну, якщо зникло й це: `/data/tuya-bridge/run.sh stop`, потім
  `sed -i '\#/data/tuya-bridge/run.sh#d' /data/rc.local` і `rm -r /data/tuya-bridge /data/tuya-bridge.prev`.
- Сторінку змінювати не треба: без моста вона просто не показує карток розеток.
