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

```powershell
powershell -ExecutionPolicy Bypass -File .\deploy-to-gx.ps1 -Gx <GX-IP>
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

```powershell
powershell -ExecutionPolicy Bypass -File ..\vm-rollback\deploy-to-gx.ps1 -Gx <GX-IP>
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

```powershell
powershell -ExecutionPolicy Bypass -File .\deploy-to-gx.ps1 -Gx <IP-GX>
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

```powershell
powershell -ExecutionPolicy Bypass -File ..\vm-rollback\deploy-to-gx.ps1 -Gx <IP-GX>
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
