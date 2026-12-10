# Changelog

Each section feeds the release: `tools/release.py <version>` reads the "Русский" and "English" lists
into `latest.json` (shown in the script's "What's new") and into the GitHub Release.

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
