# PF200 HF11 — единственные runtime-листы

В этой папке находятся ровно четыре готовых Lua-файла Tabletop Simulator. Это единственная директория проекта, в которой хранятся полные deployable-листы.

| Файл | Объект | GUID / назначение |
|---|---|---|
| `List1.lua` | List1 | `160f4e` — главный лист пары персонажа |
| `List2.lua` | List2 | `7dfd60` — второй лист той же пары |
| `Master List.lua` | Master | `2816c9` — контроллер и единая очередь сцены |
| `NPC List.lua` | NPC List | `d7e7cd` и остальные физические NPC-листы |

HF11 изменяет List2, generated Master и generated NPC. List1 остаётся побайтно неизменным. Не создавайте копии этих файлов в `source/`, `build/`, `NewDocs/` или других каталогах.

Для работы используйте файлы здесь; для генерации Master/NPC изменяйте исходные модули в `source/` и запускайте `python -X utf8 tools/project.py build`. List1 и List2 — канонические runtime; Master и NPC генерируются в эту же папку из исходников. `source/npc/template.lua` — исходный шаблон NPC, не дополнительная готовая копия runtime-листа.
