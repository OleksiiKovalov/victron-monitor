# Victron GX Monitor

**[English](#english) · [Українська](#українська)**

---

## English

A one-file web dashboard for Victron GX devices on Venus OS (MultiPlus-II GX, Cerbo GX, …).
No cloud, no install, no internet: it talks to the GX over your local network.

Made for power outages. At a glance it answers two questions:

- **How long will the battery last** if the grid goes down right now?
- **How long will it take to charge** once the grid comes back?

And it lets you lower the input current or the charge current with one tap when the grid
(or a generator, or a stabilizer) is weak.

![Screenshot](docs/screenshot-en.png)

**What it shows**

- Battery charge, time to full and time to the reserve. The current mode shows actual
  figures; the other one shows a forecast for "if we switch now".
- Grid and inverter load in % with colour zones.
- Quick buttons for the input current limit and the charge current (the values are set in ⚙).
- Wall/tablet mode, grid-loss alerts, a 15-minute chart, and UA / EN.
- Optional: Tuya smart plugs (state, power, on/off) through a small bridge on the GX, see [Smart plugs (Tuya)](#smart-plugs-tuya).

> Written by Claude Code under the guidance of a human.
>
> *"Why do I need this? Can't I just vibe-code it myself?"*
> Of course you can. But why, if it's already done? All that's left is to open the page.

### Try it

Open `victron-monitor.html?demo=1` in a browser. The data are simulated and nothing is sent anywhere.

### Connect to your GX

1. On the GX, enable MQTT on LAN (plaintext):
   *Settings → Services* (newer firmware: *Settings → Integrations*) → *MQTT*.
2. Open `victron-monitor.html` on a computer in the same network.
3. In ⚙ Settings, enter the GX address `ws://<GX-IP>:9001` (or open `victron-monitor.html?host=<GX-IP>`).

### Phones and tablets: host the page on the GX

A file opened from a messenger can't reach your local network. Put the page on the GX instead:
it will open at `http://<GX-IP>/monitor/` on any device in the network and connect by itself.
The page survives firmware updates.

#### Enable SSH on the GX (once)

The page is copied to the GX over SSH, which is off by default. On the GX (its screen or VRM → Remote Console):

1. *Settings → General → Access level → Superuser*, in two steps: **Superuser cannot be reached from *User***,
   only from *User & Installer*.
   1. First set *Access level* to *User & Installer* (password `ZZZ`, three capital Latin Z).
   2. Then, still in *User & Installer*, select *Access level* and hold the "right" button for about 5 s
      (in the Remote Console in a browser: the → key on the keyboard): *Superuser* appears in the list. Select it.
   Newer firmware may name the menu a little differently (for example *Settings → General → Access & Security*); the items are the same.
2. On the same page: *Set root password*. The deploy script asks for this password (typing is not shown, that is normal).
3. On the same page: turn on *SSH on LAN*.

If the deploy stops with `Copy failed (exit code 255)`, run `ssh root@<GX-IP>` and read the message:

- `Connection refused`: *SSH on LAN* is still off;
- `Connection timed out`: wrong IP, or the computer is in another network (check the IP in *Settings → Ethernet* or *Wi-Fi*);
- `Permission denied`: wrong root password, set it again (step 2);
- `REMOTE HOST IDENTIFICATION HAS CHANGED`: another device used to have this IP, or the GX was reinstalled.
  Run `ssh-keygen -R <GX-IP>` and try again.

After deploying you can turn *SSH on LAN* off and set *Access level* back to *User*: the page keeps working.
Turn SSH on again only to update the page.
If changing *Access level* asks for a password, the default one is `ZZZ` (three capital Latin Z; this is not the root password).
Turning *SSH on LAN* off is what matters; *Access level* only shows or hides menu items on the GX itself.

#### Deploy

Windows. Once: copy `config.local.example.json` to `config.local.json` and put the GX address into `gx.host`
(`gx.user` is `root`; `gx.ssh_key` is an optional private key file, then no password is asked).
`config.local.json` holds everything specific to your installation and stays on your computer: it is in `.gitignore`.
The scripts themselves contain no addresses, logins, tokens or keys.

```powershell
powershell -ExecutionPolicy Bypass -File .\deploy-to-gx.ps1
```

`-Gx <GX-IP>` overrides `gx.host` for one run (for example, for a second GX).

Linux / macOS:

```bash
scp victron-monitor.html install-monitor.sh root@<GX-IP>:/tmp/
ssh root@<GX-IP> 'mkdir -p /data/www/monitor && { [ ! -f /data/www/monitor/index.html ] || cp -p /data/www/monitor/index.html /data/www/monitor/index.prev.html; } && mv /tmp/victron-monitor.html /data/www/monitor/index.html && mv /tmp/install-monitor.sh /data/www/ && chmod 755 /data/www/install-monitor.sh && /data/www/install-monitor.sh'
```

To update, run the same command again. The previous page is kept as `/data/www/monitor/index.prev.html`; see [DEPLOY.md](DEPLOY.md) for checks and rollback.

### Smart plugs (Tuya)

The page can show Tuya / Smart Life Wi-Fi plugs (on/off, power, voltage, current) and switch them.
A browser cannot talk to a Tuya plug directly (the local Tuya protocol is encrypted raw TCP), so a small bridge does it:
`tuya-bridge/tuya_bridge.py` with [TinyTuya](https://github.com/jasonacox/tinytuya), running on the GX.

- It is a **separate process**: it does not use D-Bus, MQTT or nginx and knows nothing about the inverter. It only
  listens on its own port 8765 and talks to the plugs over the local network (no cloud).
- It runs with a low CPU priority and a memory cap, a watchdog restarts it if it exits, and it survives firmware updates.
  If it stops, the plug cards disappear and everything else works as before.
- The page finds the bridge by itself on the GX it was opened from (`http://<GX-IP>:8765`).
  Another address, or `-` to turn the cards off, goes into ⚙ Settings → Smart plugs.

What you need:

1. The plug's `dev_id` and `local_key`: once, with `python -m tinytuya wizard` (it needs a free Tuya IoT developer
   account). The key changes if the plug is reset and added to the app again.
2. A fixed IP for the plug (a DHCP reservation in the router) and its protocol version (the wizard shows it).
   Versions 3.1–3.4 work as is; 3.5 needs AES-GCM, which the pure-Python AES on the GX cannot do (the check before
   installing says so).
3. Python with pip on your computer: the GX has Python but no pip, so the deploy script downloads TinyTuya
   for the GX's Python version and copies it.

Fill in the `tuya` section of `config.local.json` (one entry per plug in `devices`).

**Check it on your computer first** (needs `pip install tinytuya`; it only reads the plug's state, nothing is installed
anywhere):

```powershell
python tuya-bridge\tuya_bridge.py --check --config config.local.json
```

It prints the relay state, power and voltage of every plug. If a plug answers `Unexpected Payload (904)` or
`Check device key or version (914)`, the check tries the other protocol versions and tells you which one to put into
`"version"`; if none works, the `dev_id` or `local_key` is wrong.

The whole thing (bridge + page) can be tried on the computer too: start the bridge in one window and a web server
for the page in another, then open `http://localhost:8000/victron-monitor.html`. The page finds the bridge on
`localhost:8765` by itself.

```powershell
python tuya-bridge\tuya_bridge.py --config config.local.json
```

```powershell
python -m http.server 8000 --bind 127.0.0.1
```

Then install it on the GX:

```powershell
powershell -ExecutionPolicy Bypass -File .\deploy-tuya-bridge.ps1
```

Before installing, the script queries every plug once (read only). If that fails, nothing on the GX is changed
(`-Force` installs anyway, e.g. when a plug is just unplugged now). Only the `tuya` section is copied to the GX
(`/data/tuya-bridge/config.json`, readable by root only). `-Rollback` goes back to the previous version,
`-Remove` deletes the bridge. Details: [DEPLOY.md](DEPLOY.md#smart-plug-bridge-optional).

Protection: the bridge answers only pages served by the same host (other origins: `tuya.allow_origins`), switching needs
a JSON request (a foreign web page cannot fire it with a plain form), a plug cannot be switched more often than every 2 s,
and `tuya.token` (optional) requires a token, which is then entered in ⚙ Settings.
Turning a plug off asks for confirmation.

### URL parameters

| Parameter | Meaning |
|---|---|
| `?host=192.168.1.50` | GX address |
| `?wall=1` | wall/tablet mode |
| `?lang=en` / `?lang=uk` | language |
| `?demo=1` | demo with simulated data |

### Caution

The limit buttons **write settings to your GX**. Know what you are changing; use at your own risk.
Tested on a MultiPlus-II GX 48/3000 with a Pylontech battery.
This is not a Victron Energy product and is not affiliated with Victron Energy.

### License

[MIT](LICENSE)

---

## Українська

Вебпанель в одному файлі для пристроїв Victron GX на Venus OS (MultiPlus-II GX, Cerbo GX, …).
Без хмари, без встановлення, без інтернету: працює з GX через локальну мережу.

Зроблено для відключень світла. Одним поглядом відповідає на два питання:

- **На скільки вистачить батареї**, якщо мережа зникне просто зараз?
- **Скільки часу знадобиться на заряд**, коли світло повернеться?

А ще дає одним дотиком зменшити вхідний струм або струм заряду, коли мережа
(чи генератор, чи стабілізатор) слабка.

![Скриншот](docs/screenshot-uk.png)

**Що показує**

- Заряд батареї, час до повного заряду і до резерву. Поточний режим показує фактичні
  цифри, інший — прогноз «якщо перемкнемося зараз».
- Навантаження мережі та інвертора у % з кольоровими зонами.
- Швидкі кнопки вхідного струму і струму заряду (значення задаються в ⚙).
- Настінний режим для планшета, сповіщення про зникнення мережі, графік за 15 хвилин, UA / EN.
- За бажанням: розумні розетки Tuya (стан, потужність, увімкнути/вимкнути) через невеликий міст на GX, див. [Розумні розетки (Tuya)](#розумні-розетки-tuya).

> Написано Claude Code під керівництвом людини.
>
> *«А навіщо воно мені, я що, сам такого не навайбкоджу?»*
> Звісно, навайбкодиш. Але навіщо, якщо це вже зроблено? Залишилося просто відкрити сторінку.

### Спробувати

Відкрийте в браузері `victron-monitor.html?demo=1`. Дані симулюються, нікуди нічого не надсилається.

### Підключення до GX

1. На GX увімкніть MQTT у локальній мережі (plaintext):
   *Settings → Services* (у новій прошивці: *Settings → Integrations*) → *MQTT*.
2. Відкрийте `victron-monitor.html` на комп'ютері в тій самій мережі.
3. У ⚙ Налаштуваннях вкажіть адресу GX `ws://<IP-GX>:9001` (або відкрийте `victron-monitor.html?host=<IP-GX>`).

### Телефони й планшети: сторінка на самому GX

Файл, відкритий з месенджера, не бачить локальну мережу. Покладіть сторінку на GX:
вона відкриватиметься за адресою `http://<IP-GX>/monitor/` з будь-якого пристрою в мережі
й сама підключатиметься. Оновлення прошивки сторінку не видаляє.

#### Увімкнути SSH на GX (один раз)

Сторінка копіюється на GX через SSH, а він за замовчуванням вимкнений. На GX (на його екрані або VRM → Remote Console):

1. *Settings → General → Access level → Superuser*, у два кроки: **із режиму *User* до *Superuser* перейти не можна**,
   лише з *User & Installer*.
   1. Спочатку встановіть *Access level* на *User & Installer* (пароль `ZZZ`, три великі латинські Z).
   2. Потім, ще в режимі *User & Installer*, виберіть *Access level* і утримуйте кнопку «вправо» приблизно 5 с
      (у Remote Console в браузері — клавіша → на клавіатурі): у списку з’явиться *Superuser*. Виберіть його.
   У новій прошивці меню може називатися трохи інакше (наприклад, *Settings → General → Access & Security*); пункти ті самі.
2. На тій самій сторінці: *Set root password*. Скрипт деплою питатиме цей пароль (символи під час введення не видно, це нормально).
3. На тій самій сторінці: увімкніть *SSH on LAN*.

Якщо деплой зупинився з `Copy failed (exit code 255)`, виконайте `ssh root@<IP-GX>` і прочитайте повідомлення:

- `Connection refused`: *SSH on LAN* досі вимкнено;
- `Connection timed out`: неправильний IP або комп'ютер в іншій мережі (IP видно в *Settings → Ethernet* чи *Wi-Fi*);
- `Permission denied`: неправильний пароль root, задайте його знову (крок 2);
- `REMOTE HOST IDENTIFICATION HAS CHANGED`: раніше цей IP мав інший пристрій або GX перевстановлювали.
  Виконайте `ssh-keygen -R <IP-GX>` і спробуйте ще раз.

Після деплою *SSH on LAN* можна вимкнути, а *Access level* повернути на *User*: сторінка працюватиме далі.
Вмикайте SSH знову лише для оновлення сторінки.
Якщо під час зміни *Access level* GX питає пароль, стандартний — `ZZZ` (три великі латинські Z; це не пароль root).
Головне — вимкнути *SSH on LAN*; *Access level* лише показує чи ховає пункти меню на самому GX.

#### Деплой

Windows. Один раз: скопіюйте `config.local.example.json` у `config.local.json` і впишіть адресу GX у `gx.host`
(`gx.user` — `root`; `gx.ssh_key` — необов’язковий файл приватного ключа, тоді пароль не питатиметься).
У `config.local.json` зібрано все, що стосується саме вашої установки, і він лишається на вашому комп’ютері: файл є в `.gitignore`.
У самих скриптах немає ні адрес, ні логінів, ні токенів, ні ключів.

```powershell
powershell -ExecutionPolicy Bypass -File .\deploy-to-gx.ps1
```

`-Gx <IP-GX>` на один запуск замінює `gx.host` (наприклад, для другого GX).

Linux / macOS:

```bash
scp victron-monitor.html install-monitor.sh root@<IP-GX>:/tmp/
ssh root@<IP-GX> 'mkdir -p /data/www/monitor && { [ ! -f /data/www/monitor/index.html ] || cp -p /data/www/monitor/index.html /data/www/monitor/index.prev.html; } && mv /tmp/victron-monitor.html /data/www/monitor/index.html && mv /tmp/install-monitor.sh /data/www/ && chmod 755 /data/www/install-monitor.sh && /data/www/install-monitor.sh'
```

Щоб оновити, запустіть ту саму команду ще раз. Попередня версія сторінки зберігається як `/data/www/monitor/index.prev.html`; перевірки й відкат — у [DEPLOY.md](DEPLOY.md).

### Розумні розетки (Tuya)

Сторінка вміє показувати Wi-Fi розетки Tuya / Smart Life (увімкнено чи ні, потужність, напруга, струм) і перемикати їх.
Браузер не може говорити з розеткою Tuya напряму (локальний протокол Tuya — зашифрований «сирий» TCP), тож це робить
невеликий міст: `tuya-bridge/tuya_bridge.py` на основі [TinyTuya](https://github.com/jasonacox/tinytuya), який працює на GX.

- Це **окремий процес**: він не користується D-Bus, MQTT чи nginx і нічого не знає про інвертор. Він лише слухає
  свій порт 8765 і говорить з розетками через локальну мережу (без хмари).
- Працює з низьким пріоритетом процесора й обмеженням пам’яті, сторож перезапускає його, якщо він завершився,
  а оновлення прошивки його не видаляє. Якщо міст зупиниться, картки розеток зникнуть, а все інше працюватиме як раніше.
- Сторінка сама знаходить міст на тому GX, з якого її відкрито (`http://<IP-GX>:8765`).
  Іншу адресу або `-`, щоб вимкнути картки, можна вказати в ⚙ Налаштування → Розумні розетки.

Що потрібно:

1. `dev_id` і `local_key` розетки: один раз, через `python -m tinytuya wizard` (потрібен безкоштовний акаунт
   розробника Tuya IoT). Ключ змінюється, якщо розетку скинути й заново додати в застосунок.
2. Постійна IP-адреса розетки (резервування DHCP у роутері) і версія її протоколу (wizard її показує).
   Версії 3.1–3.4 працюють як є; 3.5 потребує AES-GCM, якого не вміє AES на чистому Python на GX
   (перевірка перед встановленням про це скаже).
3. Python з pip на комп’ютері: на GX є Python, але немає pip, тож скрипт деплою сам завантажує TinyTuya
   під версію Python на GX і копіює її.

Заповніть розділ `tuya` у `config.local.json` (по одному запису на розетку в `devices`).

**Спершу перевірте на своєму комп’ютері** (потрібен `pip install tinytuya`; перевірка лише читає стан розетки,
нічого ніде не встановлюється):

```powershell
python tuya-bridge\tuya_bridge.py --check --config config.local.json
```

Вона покаже стан реле, потужність і напругу кожної розетки. Якщо розетка відповідає `Unexpected Payload (904)` або
`Check device key or version (914)`, перевірка спробує інші версії протоколу й підкаже, яку вписати в `"version"`;
якщо не підходить жодна, неправильний `dev_id` або `local_key`.

Усе разом (міст + сторінку) теж можна спробувати на комп’ютері: в одному вікні запустіть міст, в іншому — вебсервер
для сторінки й відкрийте `http://localhost:8000/victron-monitor.html`. Сторінка сама знайде міст на `localhost:8765`.

```powershell
python tuya-bridge\tuya_bridge.py --config config.local.json
```

```powershell
python -m http.server 8000 --bind 127.0.0.1
```

Потім встановіть на GX:

```powershell
powershell -ExecutionPolicy Bypass -File .\deploy-tuya-bridge.ps1
```

Перед встановленням скрипт один раз опитує кожну розетку (лише читання). Якщо не вдалося, на GX нічого не змінюється
(`-Force` встановить усе одно, наприклад, якщо розетку просто зараз вимкнено з мережі). На GX копіюється лише розділ
`tuya` (`/data/tuya-bridge/config.json`, читати може тільки root). `-Rollback` повертає попередню версію,
`-Remove` видаляє міст. Подробиці: [DEPLOY.md](DEPLOY.md#міст-розумних-розеток-необовязково).

Захист: міст відповідає лише сторінкам із того самого хоста (інші — через `tuya.allow_origins`), для перемикання
потрібен JSON-запит (чужа вебсторінка не зможе надіслати його звичайною формою), розетку не можна перемикати частіше
ніж раз на 2 с, а `tuya.token` (необов’язково) вимагає токен, який тоді вписується в ⚙ Налаштування.
Вимкнення розетки сторінка перепитує.

### Параметри адреси

| Параметр | Значення |
|---|---|
| `?host=192.168.1.50` | адреса GX |
| `?wall=1` | настінний режим |
| `?lang=uk` / `?lang=en` | мова |
| `?demo=1` | демо із симульованими даними |

### Обережно

Кнопки лімітів **записують налаштування у ваш GX**. Розумійте, що змінюєте; використовуйте на власний ризик.
Перевірено на MultiPlus-II GX 48/3000 з батареєю Pylontech.
Це не продукт Victron Energy і не пов'язано з Victron Energy.

### Ліцензія

[MIT](LICENSE)
