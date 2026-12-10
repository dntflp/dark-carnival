# Changelog

Each section feeds the release: `tools/release.py <version>` reads the "Русский" and "English" lists
into `latest.json` (shown in the script's "What's new") and into the GitHub Release.

## 0.1.0-beta.14

### Русский
- Анекдоты в чат: тумблер «Анекдоты в чат» в основных настройках (по умолчанию выключен). В каждой новой комнате бот пишет в чат матча короткую шутку, не чаще раза в минуту; шутки не повторяются, пока не кончится список
- Прожектор Cogliacci: если доджер Umbrella уводит героя из круга в темноту или держит вне круга, бот забирает управление и возвращает героя в круг. На финальном боссе так умирали дважды
- Снаряды колеса Cogliacci (по 2000 урона) — опасная зона вокруг снаряда и впереди по ходу полёта
- На низком HP (меньше 45%) бот не идёт за лутом к боссу, кроме лечения и жизней: на 4-м раунде Арк вернулся за предметом к Тайдхантеру и погиб от Gush

### English
- Jokes in chat: the "Jokes in Chat" switch in the general settings (off by default). On every new room the bot posts a short joke to the match chat, at most once a minute; none repeats until the list is used up
- Cogliacci's spotlight: when Umbrella's Dodger takes the hero out of the ring into the dark, or keeps it outside, the bot takes over and walks back in. Two deaths on the final boss came from this
- Cogliacci's wheel projectiles (2000 a hit) are hazard zones around them and along their path
- Low on health (under 45%) the bot doesn't walk to loot next to a boss, except healing and lives: at round 4 Arc went back for an item next to Tidehunter and died to Gush

## 0.1.0-beta.13

### Русский
- Arc Warden: купол (Magnetic Field) ставится под себя, когда начинается бой, а не на крипов
- Arc Warden: бот управляет клоном (Tempest Double) — клон бьёт врага рядом с героем, кастует свои спелы и пользуется своими предметами, а без врагов идёт за героем, а не стоит там, где появился
- Arc Warden: Tempest Double и Runic Infusion бот кастует рядом с собой, когда начинается серьёзный бой (босс, пачка или герой ранен), а не в середину толпы; руны бот подбирает
- Клона бот не считает союзником: не ждёт его у барьера и в мини-играх, не бьёт в «Большой драке»
- Тумблер «Выход из зон» (Бой): выключает наш выход из зон и перехват у доджера, тогда от зон уклоняется только доджер Umbrella. Анализатор делит матчи по этому тумблеру
- Мячи Cogliacci — опасная зона: бот выходит из-под них сам, в том числе забирая управление у доджера
- Журнал: у безымянных юнитов рядом с крупным ударом записываются класс и модификаторы — чтобы понять, чем бьёт колесо Cogliacci

### English
- Arc Warden: Magnetic Field goes under the hero once the fight is on, not onto the creeps
- Arc Warden: the bot drives the Tempest Double: it hits the enemy near the hero, casts its own spells and uses its own items, and with no enemy around follows the hero instead of standing where it appeared
- Arc Warden: Tempest Double and Runic Infusion go next to the hero once a real fight is on (a boss, a pack, or the hero hurt), not into the middle of the crowd; the bot picks up the runes
- The double is not taken for a teammate: no waiting for it at the barrier or in minigames, no hitting it in Big Top Brawl
- "Step Out of Hazards" switch (Combat): turns off our own step out of zones and the takeover from the Dodger, leaving zones to Umbrella's Dodger. The analyzer splits matches by it
- Cogliacci's bouncing balls are hazard zones: the bot steps out from under them, taking over from the Dodger if needed
- Run log: nameless units near a big hit are logged with their class and modifiers, to learn what Cogliacci's wheel hits with

## 0.1.0-beta.12

### Русский
- Жизни больше не съедают всё золото: бот покупает жизнь раньше предметов, только когда осталась последняя; до максимума — в последней лавке перед Cogliacci и когда сборка готова. На сложности 5 Снайпер к 9-му раунду потратил на жизни 7200 золота и остался без единого готового предмета
- Лавка считает жизни по сердцам у портретов: свой ряд сердец в лавке всегда показывал «2 из 3»
- На низком HP в толпе бот больше не рвётся к открытому выходу и не стоит на месте: сначала отходит от толпы, дверь не закроется
- На этапе с боссом на низком HP, если рядом никого, бот держится от босса подальше и подлечивается (до 8 с), а не идёт к нему
- Журнал: сколько раз бот забрал управление у доджера

### English
- Lives no longer eat all the gold: the bot buys a life before items only when one is left; it fills up in the last shop before Cogliacci and once the build is done. At difficulty 5 Sniper had spent 7200 gold on lives by round 9 and had not one finished item
- The shop counts lives by the hearts under the portraits: its own row of hearts always read "2 of 3"
- Low on health in a crowd the bot no longer pushes for the open exit or freezes there: it gets clear of the crowd first, the door stays open
- Low on health on a boss stage with nobody else near, the bot keeps away from the boss to heal a bit (up to 8 s) instead of walking up to it
- Run log: how many times the bot took over from the Dodger

## 0.1.0-beta.11

### Русский
- Бот выходит из зоны и тогда, когда уклоняется доджер Umbrella: если доджер водит героя внутри известной зоны, бот забирает управление и выходит сам
- На низком HP бот отходит и от урона издалека (бомбы, пушки, разряды), а не только когда рядом милишники
- Не идёт на босса или кастера с HP ниже 40% (порог зависит от профиля), сначала подлечивается
- Новые зоны: удар гаолера, сеть Наги, разряд и взрыв элиток; паутина Бруды зоной не считается
- Журнал: каждый удар на пятую часть HP и больше записывается вместе с тем, что было вокруг, — чтобы узнать зоны, которых бот пока не видит (колесо Cogliacci)

### English
- The bot steps out of a hazard even while Umbrella's Dodger is dodging: when the Dodger keeps the hero inside a known zone, the bot takes over and walks out
- At low health the bot backs off from damage at range too (bombs, cannons, shocks), not only with melee around
- It doesn't walk into a boss or a caster under 40% health (the line depends on the profile); it heals up first
- New zones: the gaoler's smash, Naga's net, the elites' shock and blast; Broodmother's web is not a zone
- Run log: every hit of a fifth of health or more is logged with what stood around, to learn the zones the bot can't see yet (Cogliacci's wheel)

## 0.1.0-beta.10

### Русский
- Бот сам выходит из опасных зон: раньше он ждал, что его выведет уклонятор Umbrella, а тот не знает спелов карнавала (пироги катапульт, удары клоунов, лужи, колесо Cogliacci)
- Зоны берутся из радиуса самого спела, а для известных зон без радиуса — из таблицы; замах прицельного спела (волна, линия) — полоса перед врагом
- Здоровье оценивается с учётом входящего урона: если пачка снимает 60% за две секунды, бот отходит сразу, а не на 40%
- На низком HP бот выходит из боя и держится в стороне, пока не подлечится (не дольше 8 с); порог зависит от профиля
- Не лутает, пока по нему идёт сильный урон
- Журнал: жизни читаются у портретов, а не в лавке; итоги раунда со звёздами записываются каждый раунд; этапы подписаны своим именем; видно, какая задача тормозит
- Анализатор отделяет смерти бота от смертей, когда игрок вёл героя сам

### English
- The bot steps out of hazard zones itself: before, it waited for Umbrella's Dodger, which doesn't know the carnival's spells (catapult pies, clown smashes, pools, Cogliacci's wheel)
- A zone takes its spell's own radius, else a table entry for known zones with no readable radius; an aimed spell being wound up (a wave, a line) is a strip in front of the enemy
- Health is judged with the damage coming in: when a pack takes 60% in two seconds the bot backs off at once, not at 40%
- At low health the bot leaves the fight and keeps away until healed a bit (8 s at most); the line depends on the profile
- No looting while taking heavy damage
- Run log: lives are read under the portraits, not in the shop; the round summary with its stars is logged every round; stages carry their own name; the slow task is shown
- The analyzer tells the bot's own deaths from those with the player steering

## 0.1.0-beta.9

### Русский
- Исправлена сложность: подсказки лавки и автозакуп смотрели статистику соседней, более сложной сложности
- Plague Ward больше не считается сорвавшимся кастом и не блокируется (каст засчитывается и по заряду, и по мане)
- Журнал больше не отклоняется из-за обрезанной русской буквы; сервер принимает такие журналы
- Журнал: жизни в конце этапа, звёзды и их причины с экрана итогов раунда, какая часть тика тормозит

### English
- Difficulty fixed: shop hints and auto-buy were reading the stats of the next, harder difficulty
- Plague Ward is no longer taken for a failed cast and held back (a used charge or spent mana counts too)
- A log is no longer refused over a cut Cyrillic letter; the receiver accepts such logs
- Run log: lives at the end of a stage, stars and what they are for from the round summary, which part of a tick is slow

## 0.1.0-beta.8

### Русский
- Журнал матча закрывается и отправляется, даже если игру покинули с экрана итогов (быстрый выход): раньше он оставался открытым, и следующий матч дописывался в тот же неотправленный файл
- Каждый матч — свой журнал: смена матча определяется по его ID и по игровому времени

### English
- The match log is closed and sent even when the game is left from the result screen (fast leave): before, it stayed open and the next match was appended to the same unsent file
- Every match gets its own log: a new match is told by its id and by the game clock

## 0.1.0-beta.7

### Русский
- Ульт Веномансера (Noxious Plague) — только в 10+ врагов или по боссу; стак собирается под это правило
- Каст проверяется: если приказ не сработал, бот не долбит ту же цель снова (было 24 «каста» в пустоту на Cogliacci)
- Общий порог стака мягче: 4 моба или 45% врагов рядом вместо 60%
- С низким HP под давлением бот больше не тянется к выходу через толпу; в огромную толпу у двери не лезет даже с полным HP
- Журнал: итог каждого этапа (время, смерти, уровень, предметы, на что ушло время, кто сколько нанёс урона), урон перед смертью, сорвавшиеся касты, варианты у NPC, настройки и сложность из лобби, радиусы неизвестных опасных зон

### English
- Venomancer's ultimate (Noxious Plague) only into 10+ enemies or at a boss; gathers follow that rule
- Casts are checked: an order that didn't go off isn't repeated on the same target (24 empty "casts" at Cogliacci before)
- The general pack rule is softer: 4 creeps or 45% of the enemies around instead of 60%
- With low HP under pressure the bot no longer drags toward the exit through a crowd; it doesn't rush into a huge crowd at the door even at full HP
- Run log: a summary of every stage (time, deaths, level, items, where the time went, damage by source), damage before each death, failed casts, NPC options, settings and lobby difficulty, radii of unknown hazard zones

## 0.1.0-beta.6

### Русский
- Разведка для будущей логики «добиваем звёзды»: журнал матча записывает, как режим показывает звёзды и жизни (элементы интерфейса, поля режима, модификаторы героя). Поведение бота не меняется

### English
- Scouting for the upcoming "push for stars" logic: the match log records how the mode shows stars and lives (HUD panels, game mode fields, hero modifiers). The bot plays as before

## 0.1.0-beta.5

### Русский
- Журнал матча, оборванного вылетом или закрытием Dota, при следующем запуске закрывается с пометкой «прерван» и всё равно отправляется

### English
- A match cut short by a crash or by closing Dota is closed as "interrupted" on the next start and still gets sent

## 0.1.0-beta.4

### Русский
- «Тест отправки» сам создаёт файл с адресом в нужной папке, если его нет, — остаётся вписать адрес
- Файл с адресом читается, как бы его ни сохранил Блокнот: с BOM, в UTF-16 или с двойным расширением .txt.txt
- Сообщения о журналах на русском и с точной причиной: нет файла (с полным путём) или в нём нет адреса

### English
- "Test Sending" creates the address file in the right folder when it is missing; just write the address in
- The address file is read however Notepad saved it: with a BOM, as UTF-16, or with a doubled .txt.txt extension
- Run log messages follow the menu language and say exactly what is wrong: no file (with the full path) or no address in it

## 0.1.0-beta.3

### Русский
- Журналы забегов: каждый матч пишется в assets\data\dc_run_*.jsonl — этапы, ворота, дочистка, стаки, ульты, смерти с последними 10 секундами перед ними, покупки, ошибки
- Отправка журналов на свой сервер: адрес в assets\data\dc_runs_endpoint.txt, кнопка «Тест отправки» в «Сервис → Отладка»
- Обновлятор видит новую версию сразу после выхода: читает манифест мимо кэшей CDN и через GitHub API
- Версия на плашке бота показывается так же, как в меню обновлений

### English
- Run logs: every match goes to assets\data\dc_run_*.jsonl — stages, gates, clear-before-exit, packs, ultimates, deaths with the 10 seconds before them, purchases, errors
- Sending logs to your own server: address in assets\data\dc_runs_endpoint.txt, a "Test Sending" button under Service → Debug
- The updater sees a new version right after release: it reads the manifest past CDN caches and through the GitHub API
- The status pill shows the version the same way as the updates menu

## 0.1.0-beta.2

### Русский
- Новое меню бота: группы «Основное», «Бой», «Задания», «Лут и выход с этапа», «Выход из матча»; обновления, совместимость и отладка — во вкладке «Сервис»
- Профиль поведения вместо «Стиля боя»: Осторожный / Сбалансированный / Фарм (по умолчанию — как раньше)
- Билды героев пересобраны по свежей статистике (44 793 матча вместо 22 388)
- Статистика сборок качается из своего зеркала, оригинальный репозиторий — запасной
- Перенесённые пункты меню один раз вернутся к значениям по умолчанию

### English
- New bot menu: General, Combat, Objectives, Loot & Stage Exit, Leaving the Match groups; updates, compatibility and debug move to a Service tab
- Behaviour profile replaces Combat Style: Careful / Balanced / Farm (the default plays as before)
- Hero builds rebuilt from fresh stats (44,793 matches instead of 22,388)
- Build stats download from our own mirror, with the original repo as the fallback
- Settings of moved menu entries return to their defaults once

## 0.1.0-beta

### Русский
- Стак и ульт: ульт и большие AoE ждут плотный стак крипов, бот сам стягивает милишников в кучу и бьёт в центр
- Noxious Plague и похожие ульты на цель летят в центр стака, а не в текущую цель
- Новая модель угроз: прогноз движения мобов (бот сам меряет точность), поле давления для кайта, зоны опасности
- Дочистка перед выходом: после открытия ворот бот добивает мобов и собирает лут (лимит в меню)
- Ульт больше не тянет к выходу на этапе с живым боссом
- Ошибки больше не скрываются: пишутся в лог со счётчиком; упавший модуль отключается, остальные работают
- Свой обновлятор: «Что нового» в меню, проверка контрольной суммы, кнопка «Откатить»; автоустановка выключена по умолчанию
- Быстрее: один снимок списка сущностей на тик вместо десятков полных переборов

### English
- Stack & Burst: ultimates and big AoE spells wait for a tight pack, the bot pulls melee creeps together and hits the middle
- Noxious Plague and similar unit-target ultimates land in the middle of the pack, not on the current target
- New threat model: enemy motion prediction (the bot measures its own accuracy), a pressure field for kiting, hazard zones
- Clear Before Exit: once the gate opens the bot finishes the mobs and picks up loot (time limit in the menu)
- No more drifting toward the exit while a killable boss is alive
- Errors are no longer hidden: logged with a counter; a module that fails to load is disabled, the rest keep working
- Own updater: "What's new" in the menu, checksum verification, a "Roll back" button; auto-install is off by default
- Faster: one entity snapshot per tick instead of dozens of full scans
