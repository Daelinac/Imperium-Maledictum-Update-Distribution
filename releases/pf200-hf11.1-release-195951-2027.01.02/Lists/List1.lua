--    Автоматизация и остальное: Daelin
--[[
=====================================================================
Imperium Maledictum · Лист персонажа №1
Версия проекта в VERSION.txt, история изменений в NewDocs/CHANGELOG.md.
=====================================================================
]]
-- true отключает запись script_state на время отладки.
-- Для обычного использования листа сохранение должно быть включено.
disableSave = false

--Цвет текста на кнопках (значения r,g,b от 0 до 1)
buttonFontColor = {0,0,0}
--Цвет фона кнопок
buttonColor = {1,1,1}
--Масштаб кнопок (по возможности не меняйте)
buttonScale = {0.1,0.1,0.1}

-- Модуль информационных кнопок талантов (реализован ниже, рядом с созданием Input).
local IMTalent = {}
local IMPrecognition = {cache={},order={},sequence=0,direct={}}
local IMLuck = {sequence=0}

-- Классический Input TTS нельзя сделать read-only параметром createInput.
-- Поэтому физически разворачиваем его обратной стороной: текст остаётся
-- читаемым благодаря зеркальному X-масштабу. После создания поля его
-- трансформацию можно менять адресно через self.editInput().
local LOCK_FLIP_ROTATION = {0,0,180}
local UNLOCK_ROTATION = {0,0,0}
local function getLockedInputScale()
    return {-buttonScale[1], buttonScale[2], buttonScale[3]}
end

-- Группы блокировки. У каждой группы есть собственный чекбокс на поверхности листа.
-- pos — локальная позиция чекбокса слева от блока. Заблокированный Input
-- разворачивается обратной стороной к игроку; отдельные кнопочные счётчики существуют
-- вне текстовых полей и при необходимости самостоятельно проверяют блокировку.
-- counter_only = true — у группы нет полей ввода, только кнопочный счётчик.
-- При переключении editInput меняет только rotation/scale нужных полей.
local LOCK_GROUPS = {
    {key = "character_traits", label = "Черты персонажа", pos = {-1.55, 0.052, -1.48},
     exact = {"name", "origin", "service", "role", "patron", "age", "eyes", "hair", "height", "weight", "dominant_hand", "traits"}},
    {key = "goals", label = "Цели", pos = {-1.52, 0.052, 0.25},
     exact = {"goals"}, indexed = {{prefix = "goals_", min = 2, max = 7, digits = 1}}},
    {key = "connections", label = "Связи", pos = {-1.52, 0.052, 0.655},
     exact = {"connections"}, indexed = {{prefix = "connections_", min = 2, max = 7, digits = 1}}},
    {key = "notes", label = "Заметки", pos = {-1.52, 0.052, 1.067}, exact = {"notes"}},
    {key = "prophecy", label = "Пророчество", pos = {-1.52, 0.052, 1.41}, exact = {"prophecy"}},
    {key = "solars", label = "Соляры", pos = {-1.52, 0.052, 1.65}, counter_only = true},
    {key = "other_currencies", label = "Другие валюты", pos = {-1.52, 0.052, 1.839},
     exact = {"currency_name_1", "currency_name_2", "currency_name_3"}},
    {key = "talents", label = "Таланты", pos = {-0.5, 0.052, 1.067},
     indexed = {{prefix = "talent_name_"}, {prefix = "talent_effect_"}}},
    {key = "factions", label = "Фракции", pos = {-0.5, 0.052, 0.25},
     indexed = {
        {prefix = "faction_name_", min = 1, max = 8, digits = 1},
        {prefix = "faction_influence_", min = 1, max = 8, digits = 1},
        {prefix = "faction_contact_", min = 1, max = 8, digits = 1},
     }},
    {key = "characteristics", label = "Характеристики", pos = {-1.3, 0.052, -1.17},
     prefixes = {"start_"}, exact = {
        "start_ws", "start_bs", "start_str", "start_tgh", "start_ag", "start_int", "start_per", "start_wil", "start_fel",
        "adv_ws", "adv_bs", "adv_str", "adv_tgh", "adv_ag", "adv_int", "adv_per", "adv_wil", "adv_fel",
     }},
    {key = "skills_specializations", label = "Навыки и специализации", pos = {-1.55, 0.052, -0.77},
     prefixes = {"adv_"}, indexed = {{prefix = "spec_name_"}, {prefix = "spec_adv_"}}},
    {key = "mutations", label = "Мутации и осквернения", pos = {0.8025, 0.052, -1.225},
     exact = {"mutations"}, indexed = {{prefix = "mutations_", min = 2, max = 8, digits = 1}}},
}

local LOCK_GROUP_BY_KEY = {}
for _, group in ipairs(LOCK_GROUPS) do
    LOCK_GROUP_BY_KEY[group.key] = group
end

-- Правила принадлежности полей описаны декларативно, как в IMLock листа 2:
-- exact — конкретные id; prefixes — любой суффикс после префикса;
-- indexed — числовой суффикс с необязательными границами min/max.
local function lockGroupMatchesField(group, id)
    for _, exactId in ipairs(group.exact or {}) do
        if exactId == id then return true end
    end
    for _, prefix in ipairs(group.prefixes or {}) do
        if id:sub(1, #prefix) == prefix then return true end
    end
    for _, rule in ipairs(group.indexed or {}) do
        local suffix = id:sub(#rule.prefix + 1)
        if id:sub(1, #rule.prefix) == rule.prefix
            and suffix:match("^%d+$") ~= nil
            and (rule.digits == nil or #suffix == rule.digits) then
            local row = tonumber(suffix)
            if row ~= nil and row >= (rule.min or 0) and (rule.max == nil or row <= rule.max) then
                return true
            end
        end
    end
    return false
end

-- Возвращает группу блокировки по стабильному id настоящего Input-поля.
-- Вычисляемые display и кнопки бросков сюда не попадают.
local lockGroupCache = {}
local function resolveTextboxLockGroup(id)
    for _, group in ipairs(LOCK_GROUPS) do
        if lockGroupMatchesField(group, id) then return group.key end
    end
    return nil
end

-- Группа поля статична, поэтому результат (в том числе «нет группы») запоминаем:
-- syncLiveInputValuesToState() обходит все поля при каждом сохранении.
local NO_LOCK_GROUP = false
local function getTextboxLockGroup(id)
    if id == nil then return nil end
    local cached = lockGroupCache[id]
    if cached == nil then
        cached = resolveTextboxLockGroup(id) or NO_LOCK_GROUP
        lockGroupCache[id] = cached
    end
    if cached == NO_LOCK_GROUP then return nil end
    return cached
end

--Дальше идёт только Lua-код — советую заняться чем-то более интересным в жизни :)



--=====================================================================
-- СТАТИЧНАЯ РАСКЛАДКА ЛИСТА (не сохраняется)
--=====================================================================
-- Все позиции, подписи, размеры и подсказки описаны здесь напрямую.
-- default у текстовых полей используется при создании нового состояния.
local SHEET_LAYOUT = {
    textbox = {
        {id = "name", pos = {-1.04, 0.052, -1.478}, rows = 1, width = 4450, font_size = 200, label = "Имя", alignment = 2, default = ""},
        {id = "origin", pos = {-0.2565, 0.052, -1.76}, rows = 1, width = 2230, font_size = 200, label = "Происхождение", alignment = 2, default = ""},
        {id = "service", pos = {0.252, 0.052, -1.76}, rows = 1, width = 2240, font_size = 200, label = "Служба", alignment = 2, default = ""},
        {id = "role", pos = {0.759, 0.052, -1.76}, rows = 1, width = 2240, font_size = 200, label = "Роль", alignment = 2, default = ""},
        {id = "patron", pos = {1.266, 0.052, -1.76}, rows = 1, width = 2240, font_size = 200, label = "Покровитель", alignment = 2, default = ""},
        {id = "age", pos = {-0.342, 0.052, -1.6185}, rows = 1, width = 1400, font_size = 200, label = "Возраст", alignment = 2, default = ""},
        {id = "eyes", pos = {-0.003, 0.052, -1.6185}, rows = 1, width = 1400, font_size = 200, label = "Глаза", alignment = 2, default = ""},
        {id = "hair", pos = {0.335, 0.052, -1.6185}, rows = 1, width = 1400, font_size = 200, label = "Волосы", alignment = 2, default = ""},
        {id = "height", pos = {0.673, 0.052, -1.6185}, rows = 1, width = 1400, font_size = 200, label = "Рост", alignment = 2, default = ""},
        {id = "weight", pos = {1.012, 0.052, -1.6185}, rows = 1, width = 1400, font_size = 200, label = "Вес", alignment = 2, default = ""},
        {id = "dominant_hand", pos = {1.351, 0.052, -1.6185}, rows = 1, width = 1400, font_size = 200, label = "Ведущая рука", alignment = 2, default = ""},
        {id = "traits", pos = {0.2525, 0.052, -1.478}, rows = 1, width = 7130, font_size = 200, label = "Отличительные черты", alignment = 2, default = ""},
        {id = "fate_current", pos = {0.145, 0.052, -1.165}, rows = 1, width = 1000, font_size = 200, label = "Текущие", alignment = 3, tooltip = "Судьба, «Текущие»: очки, доступные сейчас (не больше «Всего»). Тратятся кнопкой «Потратить Судьбу».", default = "3"},
        {id = "fate_total", pos = {0.4, 0.052, -1.165}, rows = 1, width = 1000, font_size = 200, label = "Всего", alignment = 3, tooltip = "Судьба, «Всего»: общий запас. «Текущие» возвращаются к нему при новом задании.", default = "3"},
        {id = "mutations", pos = {1.1275, 0.052, -1.2030}, rows = 1, width = 2670, font_size = 174, label = "Мутации и осквернения", alignment = 2, default = "", tooltip = "Название мутации/осквернения и её эффект."},
        {id = "mutations_2", pos = {1.1275, 0.052, -1.1505}, rows = 1, width = 2670, font_size = 174, label = "Мутации и осквернения", alignment = 2, default = "", tooltip = "Название мутации/осквернения и её эффект."},
        {id = "mutations_3", pos = {1.1275, 0.052, -1.0980}, rows = 1, width = 2670, font_size = 174, label = "Мутации и осквернения", alignment = 2, default = "", tooltip = "Название мутации/осквернения и её эффект."},
        {id = "mutations_4", pos = {1.1275, 0.052, -1.0455}, rows = 1, width = 2670, font_size = 174, label = "Мутации и осквернения", alignment = 2, default = "", tooltip = "Название мутации/осквернения и её эффект."},
        {id = "mutations_5", pos = {1.1275, 0.052, -0.9930}, rows = 1, width = 2670, font_size = 174, label = "Мутации и осквернения", alignment = 2, default = "", tooltip = "Название мутации/осквернения и её эффект."},
        {id = "mutations_6", pos = {1.1275, 0.052, -0.9405}, rows = 1, width = 2670, font_size = 174, label = "Мутации и осквернения", alignment = 2, default = "", tooltip = "Название мутации/осквернения и её эффект."},
        {id = "mutations_7", pos = {1.1275, 0.052, -0.8880}, rows = 1, width = 2670, font_size = 174, label = "Мутации и осквернения", alignment = 2, default = "", tooltip = "Название мутации/осквернения и её эффект."},
        {id = "mutations_8", pos = {1.1275, 0.052, -0.8355}, rows = 1, width = 2670, font_size = 174, label = "Мутации и осквернения", alignment = 2, default = "", tooltip = "Название мутации/осквернения и её эффект."},
        {id = "start_ws", pos = {-1.185, 0.052, -1.098}, rows = 1, width = 600, font_size = 200, label = "ББ", alignment = 3, default = ""},
        {id = "start_bs", pos = {-1.048, 0.052, -1.098}, rows = 1, width = 600, font_size = 200, label = "ДБ", alignment = 3, default = ""},
        {id = "start_str", pos = {-0.911, 0.052, -1.098}, rows = 1, width = 600, font_size = 200, label = "Сил", alignment = 3, default = ""},
        {id = "start_tgh", pos = {-0.774, 0.052, -1.098}, rows = 1, width = 600, font_size = 200, label = "Вын", alignment = 3, default = ""},
        {id = "start_ag", pos = {-0.637, 0.052, -1.098}, rows = 1, width = 600, font_size = 200, label = "Лов", alignment = 3, default = ""},
        {id = "start_int", pos = {-0.5, 0.052, -1.098}, rows = 1, width = 600, font_size = 200, label = "Инт", alignment = 3, default = ""},
        {id = "start_per", pos = {-0.363, 0.052, -1.098}, rows = 1, width = 600, font_size = 200, label = "Вос", alignment = 3, default = ""},
        {id = "start_wil", pos = {-0.226, 0.052, -1.098}, rows = 1, width = 600, font_size = 200, label = "СВ", alignment = 3, default = ""},
        {id = "start_fel", pos = {-0.09, 0.052, -1.098}, rows = 1, width = 600, font_size = 200, label = "Тов", alignment = 3, default = ""},
        {id = "adv_ws", pos = {-1.185, 0.052, -1.016}, rows = 1, width = 600, font_size = 200, label = "ББ", alignment = 3, default = ""},
        {id = "adv_bs", pos = {-1.048, 0.052, -1.016}, rows = 1, width = 600, font_size = 200, label = "ДБ", alignment = 3, default = ""},
        {id = "adv_str", pos = {-0.911, 0.052, -1.016}, rows = 1, width = 600, font_size = 200, label = "Сил", alignment = 3, default = ""},
        {id = "adv_tgh", pos = {-0.774, 0.052, -1.016}, rows = 1, width = 600, font_size = 200, label = "Вын", alignment = 3, default = ""},
        {id = "adv_ag", pos = {-0.637, 0.052, -1.016}, rows = 1, width = 600, font_size = 200, label = "Лов", alignment = 3, default = ""},
        {id = "adv_int", pos = {-0.5, 0.052, -1.016}, rows = 1, width = 600, font_size = 200, label = "Инт", alignment = 3, default = ""},
        {id = "adv_per", pos = {-0.363, 0.052, -1.016}, rows = 1, width = 600, font_size = 200, label = "Вос", alignment = 3, default = ""},
        {id = "adv_wil", pos = {-0.226, 0.052, -1.016}, rows = 1, width = 600, font_size = 200, label = "СВ", alignment = 3, default = ""},
        {id = "adv_fel", pos = {-0.09, 0.052, -1.016}, rows = 1, width = 600, font_size = 200, label = "Тов", alignment = 3, default = ""},
        {id = "goals", pos = {-1.04, 0.052, 0.305}, rows = 1, width = 4000, font_size = 200, label = "Цели", alignment = 2, default = "", tooltip = "Цели персонажа."},
        {id = "goals_2", pos = {-1.04, 0.052, 0.351}, rows = 1, width = 4000, font_size = 200, label = "Цели", alignment = 2, default = "", tooltip = "Цели персонажа."},
        {id = "goals_3", pos = {-1.04, 0.052, 0.397}, rows = 1, width = 4000, font_size = 200, label = "Цели", alignment = 2, default = "", tooltip = "Цели персонажа."},
        {id = "goals_4", pos = {-1.04, 0.052, 0.443}, rows = 1, width = 4000, font_size = 200, label = "Цели", alignment = 2, default = "", tooltip = "Цели персонажа."},
        {id = "goals_5", pos = {-1.04, 0.052, 0.489}, rows = 1, width = 4000, font_size = 200, label = "Цели", alignment = 2, default = "", tooltip = "Цели персонажа."},
        {id = "goals_6", pos = {-1.04, 0.052, 0.535}, rows = 1, width = 4000, font_size = 200, label = "Цели", alignment = 2, default = "", tooltip = "Цели персонажа."},
        {id = "goals_7", pos = {-1.04, 0.052, 0.581}, rows = 1, width = 4000, font_size = 200, label = "Цели", alignment = 2, default = "", tooltip = "Цели персонажа."},
        {id = "connections", pos = {-1.04, 0.052, 0.71}, rows = 1, width = 4000, font_size = 200, label = "Связи", alignment = 2, default = "", tooltip = "Связи персонажа."},
        {id = "connections_2", pos = {-1.04, 0.052, 0.756}, rows = 1, width = 4000, font_size = 200, label = "Связи", alignment = 2, default = "", tooltip = "Связи персонажа."},
        {id = "connections_3", pos = {-1.04, 0.052, 0.802}, rows = 1, width = 4000, font_size = 200, label = "Связи", alignment = 2, default = "", tooltip = "Связи персонажа."},
        {id = "connections_4", pos = {-1.04, 0.052, 0.848}, rows = 1, width = 4000, font_size = 200, label = "Связи", alignment = 2, default = "", tooltip = "Связи персонажа."},
        {id = "connections_5", pos = {-1.04, 0.052, 0.894}, rows = 1, width = 4000, font_size = 200, label = "Связи", alignment = 2, default = "", tooltip = "Связи персонажа."},
        {id = "connections_6", pos = {-1.04, 0.052, 0.94}, rows = 1, width = 4000, font_size = 200, label = "Связи", alignment = 2, default = "", tooltip = "Связи персонажа."},
        {id = "connections_7", pos = {-1.04, 0.052, 0.986}, rows = 1, width = 4000, font_size = 200, label = "Связи", alignment = 2, default = "", tooltip = "Связи персонажа."},
        {id = "notes", pos = {-1.04, 0.052, 1.23}, rows = 6, width = 4000, font_size = 200, label = "Заметки", alignment = 2, default = ""},
        {id = "prophecy", pos = {-1.04, 0.052, 1.533}, rows = 4, width = 4000, font_size = 200, label = "Пророчество", alignment = 2, default = ""},
        {id = "currency_name_1", pos = {-1.11, 0.052, 1.9}, rows = 1, width = 3300, font_size = 200, label = "Валюта 1", alignment = 2, default = "", tooltip = "Название дополнительной валюты 1."},
        {id = "currency_name_2", pos = {-1.11, 0.052, 1.95}, rows = 1, width = 3300, font_size = 200, label = "Валюта 2", alignment = 2, default = "", tooltip = "Название дополнительной валюты 2."},
        {id = "currency_name_3", pos = {-1.11, 0.052, 2}, rows = 1, width = 3300, font_size = 200, label = "Валюта 3", alignment = 2, default = "", tooltip = "Название дополнительной валюты 3."},
        {id = "adv_athletics", pos = {-0.775, 0.052, -0.605}, rows = 1, width = 450, font_size = 200, label = "Атлетика", alignment = 3, default = ""},
        {id = "adv_awareness", pos = {-0.775, 0.052, -0.521}, rows = 1, width = 450, font_size = 200, label = "Бдительность", alignment = 3, default = ""},
        {id = "adv_dexterity", pos = {-0.775, 0.052, -0.444}, rows = 1, width = 450, font_size = 200, label = "Ловкость рук", alignment = 3, default = ""},
        {id = "adv_discipline", pos = {-0.775, 0.052, -0.365}, rows = 1, width = 450, font_size = 200, label = "Дисциплина", alignment = 3, default = ""},
        {id = "adv_fortitude", pos = {-0.775, 0.052, -0.289}, rows = 1, width = 450, font_size = 200, label = "Стойкость", alignment = 3, default = ""},
        {id = "adv_intuition", pos = {-0.775, 0.052, -0.208}, rows = 1, width = 450, font_size = 200, label = "Чутьё", alignment = 3, default = ""},
        {id = "adv_linguistics", pos = {-0.775, 0.052, -0.128}, rows = 1, width = 450, font_size = 200, label = "Языки", alignment = 3, default = ""},
        {id = "adv_logic", pos = {-0.775, 0.052, -0.048}, rows = 1, width = 450, font_size = 200, label = "Логика", alignment = 3, default = ""},
        {id = "adv_lore", pos = {-0.775, 0.052, 0.025}, rows = 1, width = 450, font_size = 200, label = "Знания", alignment = 3, default = ""},
        {id = "adv_medicae", pos = {-0.775, 0.052, 0.105}, rows = 1, width = 450, font_size = 200, label = "Медика", alignment = 3, default = ""},
        {id = "adv_melee", pos = {0.267, 0.052, -0.605}, rows = 1, width = 450, font_size = 200, label = "Бой", alignment = 3, default = ""},
        {id = "adv_navigation", pos = {0.267, 0.052, -0.521}, rows = 1, width = 450, font_size = 200, label = "Ориентирование", alignment = 3, default = ""},
        {id = "adv_presence", pos = {0.267, 0.052, -0.444}, rows = 1, width = 450, font_size = 200, label = "Командование", alignment = 3, default = ""},
        {id = "adv_piloting", pos = {0.267, 0.052, -0.365}, rows = 1, width = 450, font_size = 200, label = "Пилотирование", alignment = 3, default = ""},
        {id = "adv_psychic_mastery", pos = {0.267, 0.052, -0.289}, rows = 1, width = 450, font_size = 200, label = "Психическое мастерство", alignment = 3, default = ""},
        {id = "adv_ranged", pos = {0.267, 0.052, -0.208}, rows = 1, width = 450, font_size = 200, label = "Стрельба", alignment = 3, default = ""},
        {id = "adv_rapport", pos = {0.267, 0.052, -0.128}, rows = 1, width = 450, font_size = 200, label = "Взаимопонимание", alignment = 3, default = ""},
        {id = "adv_reflexes", pos = {0.267, 0.052, -0.048}, rows = 1, width = 450, font_size = 200, label = "Рефлексы", alignment = 3, default = ""},
        {id = "adv_stealth", pos = {0.267, 0.052, 0.025}, rows = 1, width = 450, font_size = 200, label = "Скрытность", alignment = 3, default = ""},
        {id = "adv_tech", pos = {0.267, 0.052, 0.105}, rows = 1, width = 450, font_size = 200, label = "Техника", alignment = 3, default = ""},
        {id = "faction_name_1", pos = {-0.192, 0.052, 0.36}, rows = 1, width = 2500, font_size = 200, label = "Фракция", alignment = 2, tooltip = "Название фракции / организации.", default = ""},
        {id = "faction_influence_1", pos = {0.175, 0.052, 0.36}, rows = 1, width = 800, font_size = 190, label = "Влияние", alignment = 2, tooltip = "Влияние на фракцию. Свободное текстовое поле, без расчётов.", default = ""},
        {id = "faction_contact_1", pos = {0.897, 0.052, 0.36}, rows = 1, width = 5900, font_size = 200, label = "Контакты", alignment = 1, tooltip = "Контакты, связи и примечания по фракции.", default = ""},
        {id = "faction_name_2", pos = {-0.192, 0.052, 0.4391}, rows = 1, width = 2500, font_size = 200, label = "Фракция", alignment = 2, tooltip = "Название фракции / организации.", default = ""},
        {id = "faction_influence_2", pos = {0.175, 0.052, 0.4391}, rows = 1, width = 800, font_size = 190, label = "Влияние", alignment = 2, tooltip = "Влияние на фракцию. Свободное текстовое поле, без расчётов.", default = ""},
        {id = "faction_contact_2", pos = {0.897, 0.052, 0.4391}, rows = 1, width = 5900, font_size = 200, label = "Контакты", alignment = 1, tooltip = "Контакты, связи и примечания по фракции.", default = ""},
        {id = "faction_name_3", pos = {-0.192, 0.052, 0.5183}, rows = 1, width = 2500, font_size = 200, label = "Фракция", alignment = 2, tooltip = "Название фракции / организации.", default = ""},
        {id = "faction_influence_3", pos = {0.175, 0.052, 0.5183}, rows = 1, width = 800, font_size = 190, label = "Влияние", alignment = 2, tooltip = "Влияние на фракцию. Свободное текстовое поле, без расчётов.", default = ""},
        {id = "faction_contact_3", pos = {0.897, 0.052, 0.5183}, rows = 1, width = 5900, font_size = 200, label = "Контакты", alignment = 1, tooltip = "Контакты, связи и примечания по фракции.", default = ""},
        {id = "faction_name_4", pos = {-0.192, 0.052, 0.5975}, rows = 1, width = 2500, font_size = 200, label = "Фракция", alignment = 2, tooltip = "Название фракции / организации.", default = ""},
        {id = "faction_influence_4", pos = {0.175, 0.052, 0.5975}, rows = 1, width = 800, font_size = 190, label = "Влияние", alignment = 2, tooltip = "Влияние на фракцию. Свободное текстовое поле, без расчётов.", default = ""},
        {id = "faction_contact_4", pos = {0.897, 0.052, 0.5975}, rows = 1, width = 5900, font_size = 200, label = "Контакты", alignment = 1, tooltip = "Контакты, связи и примечания по фракции.", default = ""},
        {id = "faction_name_5", pos = {-0.192, 0.052, 0.6766}, rows = 1, width = 2500, font_size = 200, label = "Фракция", alignment = 2, tooltip = "Название фракции / организации.", default = ""},
        {id = "faction_influence_5", pos = {0.175, 0.052, 0.6766}, rows = 1, width = 800, font_size = 190, label = "Влияние", alignment = 2, tooltip = "Влияние на фракцию. Свободное текстовое поле, без расчётов.", default = ""},
        {id = "faction_contact_5", pos = {0.897, 0.052, 0.6766}, rows = 1, width = 5900, font_size = 200, label = "Контакты", alignment = 1, tooltip = "Контакты, связи и примечания по фракции.", default = ""},
        {id = "faction_name_6", pos = {-0.192, 0.052, 0.7558}, rows = 1, width = 2500, font_size = 200, label = "Фракция", alignment = 2, tooltip = "Название фракции / организации.", default = ""},
        {id = "faction_influence_6", pos = {0.175, 0.052, 0.7558}, rows = 1, width = 800, font_size = 190, label = "Влияние", alignment = 2, tooltip = "Влияние на фракцию. Свободное текстовое поле, без расчётов.", default = ""},
        {id = "faction_contact_6", pos = {0.897, 0.052, 0.7558}, rows = 1, width = 5900, font_size = 200, label = "Контакты", alignment = 1, tooltip = "Контакты, связи и примечания по фракции.", default = ""},
        {id = "faction_name_7", pos = {-0.192, 0.052, 0.835}, rows = 1, width = 2500, font_size = 200, label = "Фракция", alignment = 2, tooltip = "Название фракции / организации.", default = ""},
        {id = "faction_influence_7", pos = {0.175, 0.052, 0.835}, rows = 1, width = 800, font_size = 190, label = "Влияние", alignment = 2, tooltip = "Влияние на фракцию. Свободное текстовое поле, без расчётов.", default = ""},
        {id = "faction_contact_7", pos = {0.897, 0.052, 0.835}, rows = 1, width = 5900, font_size = 200, label = "Контакты", alignment = 1, tooltip = "Контакты, связи и примечания по фракции.", default = ""},
        {id = "faction_name_8", pos = {-0.192, 0.052, 0.9142}, rows = 1, width = 2500, font_size = 200, label = "Фракция", default = "", alignment = 2, tooltip = "Название фракции / организации."},
        {id = "faction_influence_8", pos = {0.175, 0.052, 0.9142}, rows = 1, width = 800, font_size = 190, label = "Влияние", default = "", alignment = 2, tooltip = "Влияние на фракцию. Свободное текстовое поле, без расчётов."},
        {id = "faction_contact_8", pos = {0.897, 0.052, 0.9142}, rows = 1, width = 5900, font_size = 200, label = "Контакты", default = "", alignment = 1, tooltip = "Контакты, связи и примечания по фракции."},
        {id = "spec_name_1", pos = {0.773, 0.052, -0.605}, rows = 1, width = 1800, font_size = 200, label = "Специализация", alignment = 2, default = ""},
        {id = "spec_adv_1", pos = {1.307, 0.052, -0.605}, rows = 1, width = 500, font_size = 200, label = "0", alignment = 3, default = "0"},
        {id = "spec_name_2", pos = {0.773, 0.052, -0.521}, rows = 1, width = 1800, font_size = 200, label = "Специализация", alignment = 2, default = ""},
        {id = "spec_adv_2", pos = {1.307, 0.052, -0.521}, rows = 1, width = 500, font_size = 200, label = "0", alignment = 3, default = "0"},
        {id = "spec_name_3", pos = {0.773, 0.052, -0.444}, rows = 1, width = 1800, font_size = 200, label = "Специализация", alignment = 2, default = ""},
        {id = "spec_adv_3", pos = {1.307, 0.052, -0.444}, rows = 1, width = 500, font_size = 200, label = "0", alignment = 3, default = "0"},
        {id = "spec_name_4", pos = {0.773, 0.052, -0.365}, rows = 1, width = 1800, font_size = 200, label = "Специализация", alignment = 2, default = ""},
        {id = "spec_adv_4", pos = {1.307, 0.052, -0.365}, rows = 1, width = 500, font_size = 200, label = "0", alignment = 3, default = "0"},
        {id = "spec_name_5", pos = {0.773, 0.052, -0.289}, rows = 1, width = 1800, font_size = 200, label = "Специализация", alignment = 2, default = ""},
        {id = "spec_adv_5", pos = {1.307, 0.052, -0.289}, rows = 1, width = 500, font_size = 200, label = "0", alignment = 3, default = "0"},
        {id = "spec_name_6", pos = {0.773, 0.052, -0.208}, rows = 1, width = 1800, font_size = 200, label = "Специализация", alignment = 2, default = ""},
        {id = "spec_adv_6", pos = {1.307, 0.052, -0.208}, rows = 1, width = 500, font_size = 200, label = "0", alignment = 3, default = "0"},
        {id = "spec_name_7", pos = {0.773, 0.052, -0.128}, rows = 1, width = 1800, font_size = 200, label = "Специализация", alignment = 2, default = ""},
        {id = "spec_adv_7", pos = {1.307, 0.052, -0.128}, rows = 1, width = 500, font_size = 200, label = "0", alignment = 3, default = "0"},
        {id = "spec_name_8", pos = {0.773, 0.052, -0.048}, rows = 1, width = 1800, font_size = 200, label = "Специализация", alignment = 2, default = ""},
        {id = "spec_adv_8", pos = {1.307, 0.052, -0.048}, rows = 1, width = 500, font_size = 200, label = "0", alignment = 3, default = "0"},
        {id = "spec_name_9", pos = {0.773, 0.052, 0.025}, rows = 1, width = 1800, font_size = 200, label = "Специализация", alignment = 2, default = ""},
        {id = "spec_adv_9", pos = {1.307, 0.052, 0.025}, rows = 1, width = 500, font_size = 200, label = "0", alignment = 3, default = "0"},
        {id = "spec_name_10", pos = {0.773, 0.052, 0.105}, rows = 1, width = 1800, font_size = 200, label = "Специализация", alignment = 2, default = ""},
        {id = "spec_adv_10", pos = {1.307, 0.052, 0.105}, rows = 1, width = 500, font_size = 200, label = "0", alignment = 3, default = "0"},
        {id = "talent_name_1", pos = {-0.192, 0.052, 1.175}, rows = 1, width = 2500, font_size = 200, label = "Название", alignment = 2, tooltip = "Название таланта.", default = ""},
        {id = "talent_effect_1", pos = {0.817, 0.052, 1.175}, rows = 1, width = 6750, font_size = 200, label = "Эффект", alignment = 1, tooltip = "Краткая выжимка и заметки; редактирование не меняет механику таланта.", default = ""},
        {id = "talent_name_2", pos = {-0.192, 0.052, 1.2547}, rows = 1, width = 2500, font_size = 200, label = "Название", alignment = 2, tooltip = "Название таланта.", default = ""},
        {id = "talent_effect_2", pos = {0.817, 0.052, 1.2547}, rows = 1, width = 6750, font_size = 200, label = "Эффект", alignment = 1, tooltip = "Краткая выжимка и заметки; редактирование не меняет механику таланта.", default = ""},
        {id = "talent_name_3", pos = {-0.192, 0.052, 1.3344}, rows = 1, width = 2500, font_size = 200, label = "Название", alignment = 2, tooltip = "Название таланта.", default = ""},
        {id = "talent_effect_3", pos = {0.817, 0.052, 1.3344}, rows = 1, width = 6750, font_size = 200, label = "Эффект", alignment = 1, tooltip = "Краткая выжимка и заметки; редактирование не меняет механику таланта.", default = ""},
        {id = "talent_name_4", pos = {-0.192, 0.052, 1.4141}, rows = 1, width = 2500, font_size = 200, label = "Название", alignment = 2, tooltip = "Название таланта.", default = ""},
        {id = "talent_effect_4", pos = {0.817, 0.052, 1.4141}, rows = 1, width = 6750, font_size = 200, label = "Эффект", alignment = 1, tooltip = "Краткая выжимка и заметки; редактирование не меняет механику таланта.", default = ""},
        {id = "talent_name_5", pos = {-0.192, 0.052, 1.4938}, rows = 1, width = 2500, font_size = 200, label = "Название", alignment = 2, tooltip = "Название таланта.", default = ""},
        {id = "talent_effect_5", pos = {0.817, 0.052, 1.4938}, rows = 1, width = 6750, font_size = 200, label = "Эффект", alignment = 1, tooltip = "Краткая выжимка и заметки; редактирование не меняет механику таланта.", default = ""},
        {id = "talent_name_6", pos = {-0.192, 0.052, 1.5735}, rows = 1, width = 2500, font_size = 200, label = "Название", alignment = 2, tooltip = "Название таланта.", default = ""},
        {id = "talent_effect_6", pos = {0.817, 0.052, 1.5735}, rows = 1, width = 6750, font_size = 200, label = "Эффект", alignment = 1, tooltip = "Краткая выжимка и заметки; редактирование не меняет механику таланта.", default = ""},
        {id = "talent_name_7", pos = {-0.192, 0.052, 1.652}, rows = 1, width = 2500, font_size = 200, label = "Название", alignment = 2, tooltip = "Название таланта.", default = ""},
        {id = "talent_effect_7", pos = {0.817, 0.052, 1.652}, rows = 1, width = 6750, font_size = 200, label = "Эффект", alignment = 1, tooltip = "Краткая выжимка и заметки; редактирование не меняет механику таланта.", default = ""},
        {id = "talent_name_8", pos = {-0.192, 0.052, 1.731}, rows = 1, width = 2500, font_size = 200, label = "Название", alignment = 2, tooltip = "Название таланта.", default = ""},
        {id = "talent_effect_8", pos = {0.817, 0.052, 1.731}, rows = 1, width = 6750, font_size = 200, label = "Эффект", alignment = 1, tooltip = "Краткая выжимка и заметки; редактирование не меняет механику таланта.", default = ""},
        {id = "talent_name_9", pos = {-0.192, 0.052, 1.813}, rows = 1, width = 2500, font_size = 200, label = "Название", alignment = 2, tooltip = "Название таланта.", default = ""},
        {id = "talent_effect_9", pos = {0.817, 0.052, 1.813}, rows = 1, width = 6750, font_size = 200, label = "Эффект", alignment = 1, tooltip = "Краткая выжимка и заметки; редактирование не меняет механику таланта.", default = ""},
        {id = "talent_name_10", pos = {-0.192, 0.052, 1.893}, rows = 1, width = 2500, font_size = 200, label = "Название", alignment = 2, tooltip = "Название таланта.", default = ""},
        {id = "talent_effect_10", pos = {0.817, 0.052, 1.893}, rows = 1, width = 6750, font_size = 200, label = "Эффект", alignment = 1, tooltip = "Краткая выжимка и заметки; редактирование не меняет механику таланта.", default = ""},
        {id = "talent_name_11", pos = {-0.192, 0.052, 1.9725}, rows = 1, width = 2500, font_size = 200, label = "Название", default = "", alignment = 2, tooltip = "Название таланта."},
        {id = "talent_effect_11", pos = {0.817, 0.052, 1.9725}, rows = 1, width = 6750, font_size = 200, label = "Эффект", default = "", alignment = 1, tooltip = "Краткая выжимка и заметки; редактирование не меняет механику таланта."},
    },
    display = {
        {id = "cur_ws", pos = {-1.185, 0.052, -0.936}, font_size = 200, tooltip = "ББ: Стартовое + Продвижения (1 улучшение = +1)"},
        {id = "cur_bs", pos = {-1.048, 0.052, -0.936}, font_size = 200, tooltip = "ДБ: Стартовое + Продвижения (1 улучшение = +1)"},
        {id = "cur_str", pos = {-0.911, 0.052, -0.936}, font_size = 200, tooltip = "Сила: Стартовое + Продвижения (1 улучшение = +1)"},
        {id = "cur_tgh", pos = {-0.774, 0.052, -0.936}, font_size = 200, tooltip = "Выносливость: Стартовое + Продвижения (1 улучшение = +1)"},
        {id = "cur_ag", pos = {-0.637, 0.052, -0.936}, font_size = 200, tooltip = "Ловкость: Стартовое + Продвижения (1 улучшение = +1)"},
        {id = "cur_int", pos = {-0.5, 0.052, -0.936}, font_size = 200, tooltip = "Интеллект: Стартовое + Продвижения (1 улучшение = +1)"},
        {id = "cur_per", pos = {-0.363, 0.052, -0.936}, font_size = 200, tooltip = "Восприятие: Стартовое + Продвижения (1 улучшение = +1)"},
        {id = "cur_wil", pos = {-0.226, 0.052, -0.936}, font_size = 200, tooltip = "Сила воли: Стартовое + Продвижения (1 улучшение = +1)"},
        {id = "cur_fel", pos = {-0.09, 0.052, -0.936}, font_size = 200, tooltip = "Товарищество: Стартовое + Продвижения (1 улучшение = +1)"},
        {id = "spec_total_1", pos = {1.442, 0.052, -0.605}, font_size = 200, tooltip = "Итого специализации 1"},
        {id = "spec_total_2", pos = {1.442, 0.052, -0.521}, font_size = 200, tooltip = "Итого специализации 2"},
        {id = "spec_total_3", pos = {1.442, 0.052, -0.444}, font_size = 200, tooltip = "Итого специализации 3"},
        {id = "spec_total_4", pos = {1.442, 0.052, -0.365}, font_size = 200, tooltip = "Итого специализации 4"},
        {id = "spec_total_5", pos = {1.442, 0.052, -0.289}, font_size = 200, tooltip = "Итого специализации 5"},
        {id = "spec_total_6", pos = {1.442, 0.052, -0.208}, font_size = 200, tooltip = "Итого специализации 6"},
        {id = "spec_total_7", pos = {1.442, 0.052, -0.128}, font_size = 200, tooltip = "Итого специализации 7"},
        {id = "spec_total_8", pos = {1.442, 0.052, -0.048}, font_size = 200, tooltip = "Итого специализации 8"},
        {id = "spec_total_9", pos = {1.442, 0.052, 0.025}, font_size = 200, tooltip = "Итого специализации 9"},
        {id = "spec_total_10", pos = {1.442, 0.052, 0.105}, font_size = 200, tooltip = "Итого специализации 10"},
        {id = "cur_athletics", pos = {-0.913, 0.052, -0.605}, font_size = 200, tooltip = "Базовая характеристика: Сила"},
        {id = "tot_athletics", pos = {-0.627, 0.052, -0.605}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (athletics)"},
        {id = "cur_awareness", pos = {-0.913, 0.052, -0.521}, font_size = 200, tooltip = "Базовая характеристика: Восприятие"},
        {id = "tot_awareness", pos = {-0.627, 0.052, -0.521}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (awareness)"},
        {id = "cur_dexterity", pos = {-0.913, 0.052, -0.444}, font_size = 200, tooltip = "Базовая характеристика: Ловкость"},
        {id = "tot_dexterity", pos = {-0.627, 0.052, -0.444}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (dexterity)"},
        {id = "cur_discipline", pos = {-0.913, 0.052, -0.365}, font_size = 200, tooltip = "Базовая характеристика: Сила воли"},
        {id = "tot_discipline", pos = {-0.627, 0.052, -0.365}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (discipline)"},
        {id = "cur_fortitude", pos = {-0.913, 0.052, -0.289}, font_size = 200, tooltip = "Базовая характеристика: Выносливость"},
        {id = "tot_fortitude", pos = {-0.627, 0.052, -0.289}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (fortitude)"},
        {id = "cur_intuition", pos = {-0.913, 0.052, -0.208}, font_size = 200, tooltip = "Базовая характеристика: Восприятие"},
        {id = "tot_intuition", pos = {-0.627, 0.052, -0.208}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (intuition)"},
        {id = "cur_linguistics", pos = {-0.913, 0.052, -0.128}, font_size = 200, tooltip = "Базовая характеристика: Интеллект"},
        {id = "tot_linguistics", pos = {-0.627, 0.052, -0.128}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (linguistics)"},
        {id = "cur_logic", pos = {-0.913, 0.052, -0.048}, font_size = 200, tooltip = "Базовая характеристика: Интеллект"},
        {id = "tot_logic", pos = {-0.627, 0.052, -0.048}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (logic)"},
        {id = "cur_lore", pos = {-0.913, 0.052, 0.025}, font_size = 200, tooltip = "Базовая характеристика: Интеллект"},
        {id = "tot_lore", pos = {-0.627, 0.052, 0.025}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (lore)"},
        {id = "cur_medicae", pos = {-0.913, 0.052, 0.105}, font_size = 200, tooltip = "Базовая характеристика: Интеллект"},
        {id = "tot_medicae", pos = {-0.627, 0.052, 0.105}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (medicae)"},
        {id = "cur_melee", pos = {0.138, 0.052, -0.605}, font_size = 200, tooltip = "Базовая характеристика: ББ"},
        {id = "tot_melee", pos = {0.407, 0.052, -0.605}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (melee)"},
        {id = "cur_navigation", pos = {0.138, 0.052, -0.521}, font_size = 200, tooltip = "Базовая характеристика: Интеллект"},
        {id = "tot_navigation", pos = {0.407, 0.052, -0.521}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (navigation)"},
        {id = "cur_presence", pos = {0.138, 0.052, -0.444}, font_size = 200, tooltip = "Базовая характеристика: Сила воли"},
        {id = "tot_presence", pos = {0.407, 0.052, -0.444}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (presence)"},
        {id = "cur_piloting", pos = {0.138, 0.052, -0.365}, font_size = 200, tooltip = "Базовая характеристика: Ловкость"},
        {id = "tot_piloting", pos = {0.407, 0.052, -0.365}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (piloting)"},
        {id = "cur_psychic_mastery", pos = {0.138, 0.052, -0.289}, font_size = 200, tooltip = "Базовая характеристика: Сила воли"},
        {id = "tot_psychic_mastery", pos = {0.407, 0.052, -0.289}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (psychic_mastery)"},
        {id = "cur_ranged", pos = {0.138, 0.052, -0.208}, font_size = 200, tooltip = "Базовая характеристика: ДБ"},
        {id = "tot_ranged", pos = {0.407, 0.052, -0.208}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (ranged)"},
        {id = "cur_rapport", pos = {0.138, 0.052, -0.128}, font_size = 200, tooltip = "Базовая характеристика: Товарищество"},
        {id = "tot_rapport", pos = {0.407, 0.052, -0.128}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (rapport)"},
        {id = "cur_reflexes", pos = {0.138, 0.052, -0.048}, font_size = 200, tooltip = "Базовая характеристика: Ловкость"},
        {id = "tot_reflexes", pos = {0.407, 0.052, -0.048}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (reflexes)"},
        {id = "cur_stealth", pos = {0.138, 0.052, 0.025}, font_size = 200, tooltip = "Базовая характеристика: Ловкость"},
        {id = "tot_stealth", pos = {0.407, 0.052, 0.025}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (stealth)"},
        {id = "cur_tech", pos = {0.138, 0.052, 0.105}, font_size = 200, tooltip = "Базовая характеристика: Интеллект"},
        {id = "tot_tech", pos = {0.407, 0.052, 0.105}, font_size = 200, tooltip = "Итого: характеристика + улучшения × 5 (tech)"},
        {id = "corruption_threshold", pos = {0.67, 0.052, -1.06}, font_size = 170, tooltip = "Порог риска Порчи = бонус Выносливости + бонус Силы воли. Если Порча превышает этот порог, персонажу предстоит проверка Стойкости или Дисциплины (стр. 221)."},
        {id = "corruption_mutations", pos = {0.67, 0.052, -0.993}, font_size = 142, tooltip = "Мутации / бонус Выносливости. Выше порога персонаж становится отродьем Хаоса."},
        {id = "corruption_defilements", pos = {0.67, 0.052, -0.936}, font_size = 142, tooltip = "Осквернения / бонус Силы воли. Выше порога персонаж становится отродьем Хаоса."},
    },
    -- Кнопочные счётчики (валюты и Порча). Не создают Input: значение и изменение — кнопки.
    -- Значение хранится в sheetState.counters[id] (целое >= 0). Поля записи:
    --   value_pos/value_width/value_height/value_font_size — кнопка со значением;
    --   steps — кнопки шагов {delta, label, pos}; step_button_width/step_button_height — их размер;
    --   lock_group — группа блокировки (необязательно); name_field — Input с названием валюты.
    resource_counters = {
        {id = "solars", label = "Соляры", lock_group = "solars", value_pos = {-1.048, 0.052, 1.75}, value_width = 1000, value_height = 450, value_font_size = 300, step_button_width = 350, steps = {{delta = -100, label = "-100", pos = {-1.438, 0.052, 1.75}}, {delta = -10, label = "-10", pos = {-1.358, 0.052, 1.75}}, {delta = -5, label = "-5", pos = {-1.278, 0.052, 1.75}}, {delta = -1, label = "-1", pos = {-1.198, 0.052, 1.75}}, {delta = 1, label = "+1", pos = {-0.898, 0.052, 1.75}}, {delta = 5, label = "+5", pos = {-0.818, 0.052, 1.75}}, {delta = 10, label = "+10", pos = {-0.738, 0.052, 1.75}}, {delta = 100, label = "+100", pos = {-0.658, 0.052, 1.75}}}},
        {id = "currency_1", label = "Валюта 1", name_field = "currency_name_1", lock_group = "other_currencies", value_pos = {-0.7, 0.052, 1.9}, value_width = 600},
        {id = "currency_2", label = "Валюта 2", name_field = "currency_name_2", lock_group = "other_currencies", value_pos = {-0.7, 0.052, 1.95}, value_width = 600},
        {id = "currency_3", label = "Валюта 3", name_field = "currency_name_3", lock_group = "other_currencies", value_pos = {-0.7, 0.052, 2}, value_width = 600},
        -- Порча: значение (500) и «−»/«+» (по 250) стоят вплотную, общая ширина 1000 — как у
        -- прежнего поля. Смещение шага от центра = (value_width + step_width) / 2 × 0,00022
        -- (тот же масштаб, что у ряда Соляров). lock_group нет: Порча, как и раньше, не блокируется.
        -- Порог риска считается отдельно (display «corruption_threshold»).
        {id = "corruption", label = "Порча", value_pos = {0.67, 0.052, -1.11}, value_font_size = 250, step_button_width = 260, step_button_height = 250, steps = {{delta = -1, label = "-", pos = {0.5867, 0.052, -1.11}}, {delta = 1, label = "+", pos = {0.7533, 0.052, -1.11}}}},
    },
    -- Центральная колонка блока (X=0.2725) совпадает с серединой между «Одноразово» и «Сложность».
    roll = {
        {pos = {-1.185, 0.052, -0.86}, button_label = "d100", label = "ББ", target_id = "cur_ws", width = 500, font_size = 180},
        {pos = {-1.048, 0.052, -0.86}, button_label = "d100", label = "ДБ", target_id = "cur_bs", width = 500, font_size = 180},
        {pos = {-0.911, 0.052, -0.86}, button_label = "d100", label = "Сила", target_id = "cur_str", width = 500, font_size = 180},
        {pos = {-0.774, 0.052, -0.86}, button_label = "d100", label = "Выносливость", target_id = "cur_tgh", width = 500, font_size = 180},
        {pos = {-0.637, 0.052, -0.86}, button_label = "d100", label = "Ловкость", target_id = "cur_ag", width = 500, font_size = 180},
        {pos = {-0.5, 0.052, -0.86}, button_label = "d100", label = "Интеллект", target_id = "cur_int", width = 500, font_size = 180},
        {pos = {-0.363, 0.052, -0.86}, button_label = "d100", label = "Восприятие", target_id = "cur_per", width = 500, font_size = 180},
        {pos = {-0.226, 0.052, -0.86}, button_label = "d100", label = "Сила воли", target_id = "cur_wil", width = 500, font_size = 180},
        {pos = {-0.09, 0.052, -0.86}, button_label = "d100", label = "Товарищество", target_id = "cur_fel", width = 500, font_size = 180},
        {pos = {-1.555, 0.052, -0.605}, button_label = "d100", label = "Атлетика", target_id = "tot_athletics", width = 400, font_size = 180},
        {pos = {-1.555, 0.052, -0.521}, button_label = "d100", label = "Бдительность", target_id = "tot_awareness", width = 400, font_size = 180},
        {pos = {-1.555, 0.052, -0.444}, button_label = "d100", label = "Ловкость рук", target_id = "tot_dexterity", width = 400, font_size = 180},
        {pos = {-1.555, 0.052, -0.365}, button_label = "d100", label = "Дисциплина", target_id = "tot_discipline", width = 400, font_size = 180},
        {pos = {-1.555, 0.052, -0.289}, button_label = "d100", label = "Стойкость", target_id = "tot_fortitude", width = 400, font_size = 180},
        {pos = {-1.555, 0.052, -0.208}, button_label = "d100", label = "Чутьё", target_id = "tot_intuition", width = 400, font_size = 180},
        {pos = {-1.555, 0.052, -0.128}, button_label = "d100", label = "Языки", target_id = "tot_linguistics", width = 400, font_size = 180},
        {pos = {-1.555, 0.052, -0.048}, button_label = "d100", label = "Логика", target_id = "tot_logic", width = 400, font_size = 180},
        {pos = {-1.555, 0.052, 0.025}, button_label = "d100", label = "Знания", target_id = "tot_lore", width = 400, font_size = 180},
        {pos = {-1.555, 0.052, 0.105}, button_label = "d100", label = "Медика", target_id = "tot_medicae", width = 400, font_size = 180},
        {pos = {-0.51, 0.052, -0.605}, button_label = "d100", label = "Бой", target_id = "tot_melee", width = 400, font_size = 180},
        {pos = {-0.51, 0.052, -0.521}, button_label = "d100", label = "Ориентирование", target_id = "tot_navigation", width = 400, font_size = 180},
        {pos = {-0.51, 0.052, -0.444}, button_label = "d100", label = "Командование", target_id = "tot_presence", width = 400, font_size = 180},
        {pos = {-0.51, 0.052, -0.365}, button_label = "d100", label = "Пилотирование", target_id = "tot_piloting", width = 400, font_size = 180},
        {pos = {-0.51, 0.052, -0.289}, button_label = "d100", label = "Психическое мастерство", target_id = "tot_psychic_mastery", width = 400, font_size = 180},
        {pos = {-0.51, 0.052, -0.208}, button_label = "d100", label = "Стрельба", target_id = "tot_ranged", width = 400, font_size = 180},
        {pos = {-0.51, 0.052, -0.128}, button_label = "d100", label = "Взаимопонимание", target_id = "tot_rapport", width = 400, font_size = 180},
        {pos = {-0.51, 0.052, -0.048}, button_label = "d100", label = "Рефлексы", target_id = "tot_reflexes", width = 400, font_size = 180},
        {pos = {-0.51, 0.052, 0.025}, button_label = "d100", label = "Скрытность", target_id = "tot_stealth", width = 400, font_size = 180},
        {pos = {-0.51, 0.052, 0.105}, button_label = "d100", label = "Техника", target_id = "tot_tech", width = 400, font_size = 180},
        {pos = {0.0725, 0.052, -1.35}, button_label = "d100", label = "Кубик d100", sides = 100, width = 400, font_size = 180},
        {pos = {0.1725, 0.052, -1.35}, button_label = "d20", label = "Кубик d20", sides = 20, width = 400, font_size = 180},
        {pos = {0.2725, 0.052, -1.35}, button_label = "d10", label = "Кубик d10", sides = 10, width = 400, font_size = 180},
        {pos = {0.3725, 0.052, -1.35}, button_label = "d6", label = "Кубик d6", sides = 6, width = 400, font_size = 180},
        {pos = {0.4725, 0.052, -1.35}, button_label = "d5", label = "Кубик d5", sides = 5, width = 400, font_size = 180},
    },
    specialization = {
        {select_pos = {1.101, 0.052, -0.605}, roll_pos = {0.54, 0.052, -0.605}},
        {select_pos = {1.101, 0.052, -0.521}, roll_pos = {0.54, 0.052, -0.521}},
        {select_pos = {1.101, 0.052, -0.444}, roll_pos = {0.54, 0.052, -0.444}},
        {select_pos = {1.101, 0.052, -0.365}, roll_pos = {0.54, 0.052, -0.365}},
        {select_pos = {1.101, 0.052, -0.289}, roll_pos = {0.54, 0.052, -0.289}},
        {select_pos = {1.101, 0.052, -0.208}, roll_pos = {0.54, 0.052, -0.208}},
        {select_pos = {1.101, 0.052, -0.128}, roll_pos = {0.54, 0.052, -0.128}},
        {select_pos = {1.101, 0.052, -0.048}, roll_pos = {0.54, 0.052, -0.048}},
        {select_pos = {1.101, 0.052, 0.025}, roll_pos = {0.54, 0.052, 0.025}},
        {select_pos = {1.101, 0.052, 0.105}, roll_pos = {0.54, 0.052, 0.105}},
    },
    modifier = {
        {pos = {0.0625, 0.052, -0.957}, button_label = "-30", value = -30, width = 360, font_size = 180},
        {pos = {0.1325, 0.052, -0.957}, button_label = "-20", value = -20, width = 360, font_size = 180},
        {pos = {0.2025, 0.052, -0.957}, button_label = "-10", value = -10, width = 360, font_size = 180},
        {pos = {0.2725, 0.052, -0.957}, button_label = "+0", value = 0, width = 360, font_size = 180},
        {pos = {0.3425, 0.052, -0.957}, button_label = "+20", value = 20, width = 360, font_size = 180},
        {pos = {0.4125, 0.052, -0.957}, button_label = "+40", value = 40, width = 360, font_size = 180},
        {pos = {0.4825, 0.052, -0.957}, button_label = "+60", value = 60, width = 360, font_size = 180},
    },
    -- Кнопки «Одноразово» и «Сложность» симметричны относительно центра между полями Судьбы.
    modifierDisplay = {pos = {0.4, 0.052, -0.86}, width = 1100, font_size = 150},
    rollOptions = {
        {id = "sticky", pos = {0.145, 0.052, -0.86}, button_label = "Одноразово", width = 1100, font_size = 170},
    },
    fateControls = {
        {pos = {0.145, 0.052, -1.11}, button_label = "Потратить Судьбу", action = "spend", width = 1000, font_size = 110, tooltip = "Потратить одно очко Судьбы: «Текущие» −1 («Всего» не меняется). Возвращается кнопкой «Новое задание»."},
        {pos = {0.4, 0.052, -1.11}, button_label = "Новое задание", action = "restore_session", width = 1000, font_size = 110, tooltip = "Общая команда пары: после подтверждения восстанавливает Судьбу и сессионные ресурсы листа 2."},
    },
    -- Опыт хранится в counters и отображается двумя кнопками, а не Input-полями.
    -- xpCurrent: ЛКМ — добавить ОО; ПКМ — удалить свободные ОО без изменения «Потрачено».
    xpCurrent = {pos = {1.145, 0.052, -1.478}, width = 1050, height = 224, font_size = 200},
    -- xpSpent: ЛКМ — потратить ОО (с переносом из свободного опыта); ПКМ — очистить счётчик.
    xpSpent = {pos = {1.39, 0.052, -1.478}, width = 1050, height = 224, font_size = 200},
}

-- Индекс текстовых полей по id: setTextboxValueById() через него проверяет, что поле существует.
local SHEET_INDEX = {textbox = {}}
for _, field in ipairs(SHEET_LAYOUT.textbox) do
    assert(field.id ~= nil, "раскладка: у текстового поля нет id")
    assert(SHEET_INDEX.textbox[field.id] == nil, "раскладка: повторяющийся id «" .. field.id .. "»")
    SHEET_INDEX.textbox[field.id] = field
end

--=====================================================================
-- ПРАВИЛА: ЦЕНА УЛУЧШЕНИЙ, ХАРАКТЕРИСТИКИ И УМЕНИЯ
--=====================================================================

-- Пустое производное значение не превращаем в ноль: пока исходное поле не
-- заполнено, на листе показывается «—». Это предотвращает случайный тест с целью 0.
local DERIVED_PLACEHOLDER = "—"

-- IMPERIUM MALEDICTUM: Start и Advances — разные сущности. Advances — это число
-- купленных улучшений. Вес улучшения (Основная книга, стр. 50, 90–92):
--   характеристика: +1 за улучшение; умение и специализация: +5 за улучшение.
local CHAR_ADVANCE_VALUE  = 1
local SKILL_ADVANCE_VALUE = 5
local MAX_SKILL_ADVANCES  = 4   -- умение и каждая специализация (стр. 91–92)
local MAX_CHARACTERISTIC_NORMAL = 60  -- предел обычного человека (стр. 90)

-- Характеристики: Current = Start + Advances * 1.
-- current_id совпадает с id вычисляемых полей и с target_id кнопок d100.
local IM_CHARACTERISTICS = {
    {key="ws",  label="ББ",           short="ББ",  start_id="start_ws",  advance_id="adv_ws",  current_id="cur_ws"},
    {key="bs",  label="ДБ",           short="ДБ",  start_id="start_bs",  advance_id="adv_bs",  current_id="cur_bs"},
    {key="str", label="Сила",         short="Сил", start_id="start_str", advance_id="adv_str", current_id="cur_str"},
    {key="tgh", label="Выносливость", short="Вын", start_id="start_tgh", advance_id="adv_tgh", current_id="cur_tgh"},
    {key="ag",  label="Ловкость",     short="Лов", start_id="start_ag",  advance_id="adv_ag",  current_id="cur_ag"},
    {key="int", label="Интеллект",    short="Инт", start_id="start_int", advance_id="adv_int", current_id="cur_int"},
    {key="per", label="Восприятие",   short="Вос", start_id="start_per", advance_id="adv_per", current_id="cur_per"},
    {key="wil", label="Сила воли",    short="СВ",  start_id="start_wil", advance_id="adv_wil", current_id="cur_wil"},
    {key="fel", label="Товарищество", short="Тов", start_id="start_fel", advance_id="adv_fel", current_id="cur_fel"},
}

-- Imperium Maledictum: базовая характеристика каждого умения задаётся правилами.
-- Эта таблица — единый источник связи для расчёта и кнопки d100.
local IM_SKILL_TOTALS = {
    -- key — внутренний идентификатор (совпадает с названием печатного листа); label — название из русской книги.
    {key="athletics",       label="Атлетика",               characteristic_id="cur_str", characteristic_label="Сила"},
    {key="awareness",       label="Бдительность",           characteristic_id="cur_per", characteristic_label="Восприятие"},
    {key="dexterity",       label="Ловкость рук",           characteristic_id="cur_ag",  characteristic_label="Ловкость"},
    {key="discipline",      label="Дисциплина",             characteristic_id="cur_wil", characteristic_label="Сила воли"},
    {key="fortitude",       label="Стойкость",              characteristic_id="cur_tgh", characteristic_label="Выносливость"},
    {key="intuition",       label="Чутьё",                  characteristic_id="cur_per", characteristic_label="Восприятие"},
    {key="linguistics",     label="Языки",                  characteristic_id="cur_int", characteristic_label="Интеллект"},
    {key="logic",           label="Логика",                 characteristic_id="cur_int", characteristic_label="Интеллект"},
    {key="lore",            label="Знания",                 characteristic_id="cur_int", characteristic_label="Интеллект"},
    {key="medicae",         label="Медика",                 characteristic_id="cur_int", characteristic_label="Интеллект"},
    {key="melee",           label="Бой",                    characteristic_id="cur_ws",  characteristic_label="ББ"},
    {key="navigation",      label="Ориентирование",         characteristic_id="cur_int", characteristic_label="Интеллект"},
    {key="presence",        label="Командование",           characteristic_id="cur_wil", characteristic_label="Сила воли"}, -- Presence: СВ (стр. 98)
    {key="piloting",        label="Пилотирование",          characteristic_id="cur_ag",  characteristic_label="Ловкость"},
    {key="psychic_mastery", label="Психическое мастерство", characteristic_id="cur_wil", characteristic_label="Сила воли"},
    {key="ranged",          label="Стрельба",               characteristic_id="cur_bs",  characteristic_label="ДБ"},
    {key="rapport",         label="Взаимопонимание",        characteristic_id="cur_fel", characteristic_label="Товарищество"},
    {key="reflexes",        label="Рефлексы",               characteristic_id="cur_ag",  characteristic_label="Ловкость"},
    {key="stealth",         label="Скрытность",             characteristic_id="cur_ag",  characteristic_label="Ловкость"},
    {key="tech",            label="Техника",                characteristic_id="cur_int", characteristic_label="Интеллект"},
}

local IM_SKILL_BY_KEY = {}
local IM_SKILLS_BY_CHARACTERISTIC = {}
for _, skill in ipairs(IM_SKILL_TOTALS) do
    IM_SKILL_BY_KEY[skill.key] = skill
    local list = IM_SKILLS_BY_CHARACTERISTIC[skill.characteristic_id]
    if list == nil then
        list = {}
        IM_SKILLS_BY_CHARACTERISTIC[skill.characteristic_id] = list
    end
    list[#list + 1] = skill
end

-- Атрибут и умение по id цели проверки (cur_* / tot_*). Строится один раз из
-- IM_CHARACTERISTICS и IM_SKILL_TOTALS, чтобы связь «умение → характеристика»
-- не дублировалась вручную (раньше Командование уходило листу 2 как Товарищество).
local ATTRIBUTE_BY_CHAR_ID = {}
local ROLL_TARGET_INFO = {}
local IM_CHARACTERISTIC_BY_KEY = {}
for _, ch in ipairs(IM_CHARACTERISTICS) do
    IM_CHARACTERISTIC_BY_KEY[ch.key] = ch
    ATTRIBUTE_BY_CHAR_ID[ch.current_id] = ch.key
    ROLL_TARGET_INFO[ch.current_id] = {attribute = ch.key}
end
for _, skill in ipairs(IM_SKILL_TOTALS) do
    ROLL_TARGET_INFO["tot_" .. skill.key] = {
        attribute = ATTRIBUTE_BY_CHAR_ID[skill.characteristic_id],
        skill = skill.key,
    }
end

local SPECIALIZATION_COUNT = #SHEET_LAYOUT.specialization

--=====================================================================
-- СОСТОЯНИЕ ЛИСТА И СОХРАНЕНИЕ
--=====================================================================
-- В сохранение попадают только значения, которые вводит игрок. Раскладка
-- (SHEET_LAYOUT), подписи, подсказки и вычисляемые поля берутся из кода,
-- поэтому правки кода сразу видны на всех листах.
--
--   values      — тексты полей по id                      { name = "Лео", adv_ws = "2", ... }
--   counters    — целые счётчики: валюты, Порча (corruption), свободный/потраченный опыт
--   specSkills  — умение специализации по номеру строки    { ["1"] = "melee" }
--   locks       — состояние блокировок по ключам LOCK_GROUPS
--   rollModifier, rollAdvantage, rollSticky — сложность, преимущество/помеха, режим «одноразово/постоянно»
--   diceLifetime — время жизни кубиков, сек: nil — по умолчанию (DICE_CLEANUP_DELAY_SECONDS),
--                  отрицательное (-1) — не удалять кубики автоматически
--   quietMode — тихий режим: необязательные сообщения не выводятся (см. isQuietMode)
--   corruptionWarningActive — Порча сейчас выше порога (чтобы не повторять предупреждение)
--   diceSpawnPoint — мировая точка броска кубиков (nil — позиция по умолчанию у листа)
--   linkedSheet2Guid, sharedCounters — связь с листом №2 и общие счётчики ран
--
-- SCHEMA_VERSION — текущий формат. loadState последовательно переводит схемы 24 и 25 в 26.
-- IM_SHEET1_API — версия публичного API для листа №2, публикуется через getVar() в onLoad().
local SCHEMA_VERSION = 26
IM_SHEET1_API = 42
IM_SHEET1_BONUS_SL = true -- [IMGEAR] лист 2 по нему понимает, что bonusSL применяется здесь
-- Флаги возможностей: старый лист 2 может проверять их независимо от номера API.
IM_SHEET1_ADJUST_SL = true
IM_SHEET1_FATE_API = true
IM_SHEET1_SESSION_API = true -- общая команда новой встречи для пары листов
IM_SHEET1_COMMIT_HOOK = true
IM_SHEET1_MESSAGE_COLOR_API = true -- read-only getter of the configured chat text color
IM_SHEET1_PSY_PRECOGNITION_API = true -- one-shot raw d10 reroll support for Psychic Precognition

-- Пользовательский цвет сообщений: допускается HEX RRGGBB или #RRGGBB.
-- nil означает прежнее поведение — использовать цвет самого объекта-листа.
local function normalizeChatColorHex(value)
    if type(value) ~= "string" then return nil end
    local hex = value:match("^%s*(.-)%s*$") or ""
    if hex:sub(1, 1) == "#" then hex = hex:sub(2) end
    if #hex ~= 6 or hex:match("^%x%x%x%x%x%x$") == nil then return nil end
    return string.upper(hex)
end

-- Player color is the stable UI owner for the linked List1 + List2 pair.
-- Grey is the spectator seat and is deliberately never a character owner.
IMSheetOwnerColor = IMSheetOwnerColor or {}
IMSheetOwnerColor.allowed = {
    White = true, Brown = true, Red = true, Orange = true, Yellow = true,
    Green = true, Teal = true, Blue = true, Purple = true, Pink = true,
    Navy = true, Pine = true, Mint = true, Tan = true, Sky = true, Plum = true,
    Black = true,
}
function IMSheetOwnerColor.normalize(value)
    if type(value) ~= "string" then return nil end
    local color = value:match("^%s*(.-)%s*$") or ""
    return IMSheetOwnerColor.allowed[color] and color or nil
end

-- Текущее состояние листа (глобальное: им пользуются все обработчики).
sheetState = nil
-- Вычисляемые значения (Current/Total). Не сохраняются, пересчитываются при загрузке.
local displayValues = {}
local updatingSkillTotals = false
-- Последнее содержимое публичного снимка. Не входит в script_state.
local lastSnapshotContent = nil

local function newState()
    local state = {
        schemaVersion = SCHEMA_VERSION,
        values = {},
        counters = {},
        specSkills = {},
        locks = {},
        rollModifier = 0,
        rollAdvantage = 0,
        rollSticky = false,
        quietMode = false,
        chatColorHex = nil,
        diceLifetime = nil,
        corruptionWarningActive = false,
        corruptionDecisionPending = false,
        corruptionDecisionResolved = false,
        corruptionDecisionNote = "",
        lastSessionToken = "",
        diceSpawnPoint = nil,
        linkedSheet2Guid = "",
        playerColor = nil, -- canonical UI owner for the linked List1 + List2 pair
        sharedCounters = {wounds = nil, critical_wounds = 0},
        snapshotRevision = 0, -- версия данных, которые публикуются листу №2
    }
    if IMMASTER_MODE ~= true then
        state.corruptionExtra = {}
        state.talentRuntime = {active = {}, resources = {}}
        state.talentAutomationMode = "ask"
    end
    for _, field in ipairs(SHEET_LAYOUT.textbox) do state.values[field.id] = field.default or "" end
    for _, counter in ipairs(SHEET_LAYOUT.resource_counters) do state.counters[counter.id] = 0 end
    state.counters.xp_current = 0 -- «Свободно» (ОО): основной кнопочный счётчик
    state.counters.xp_spent = 0   -- «Потрачено» (ОО): отдельный кнопочный счётчик
    for _, group in ipairs(LOCK_GROUPS) do state.locks[group.key] = false end
    return state
end

-- Накладывает сохранённые значения на чистое состояние. Неизвестные id и значения
-- неверного типа отбрасываются, так что повреждённое сохранение не ломает лист.
local function mergeSavedState(saved)
    local state = newState()
    if IMMASTER_MODE ~= true and type(IMTalent) == "table"
        and type(IMTalent.normalizeRuntime) == "function" then
        state.talentRuntime = IMTalent.normalizeRuntime(saved.talentRuntime)
    end
    state.playerColor = IMSheetOwnerColor.normalize(saved.playerColor)

    if type(saved.values) == "table" then
        for id in pairs(state.values) do
            if type(saved.values[id]) == "string" then state.values[id] = saved.values[id] end
        end
    end

    -- Счётчики: «Свободно» и «Потрачено» (ОО), ресурсы из раскладки и Порча.
    local counterIds = {"xp_current", "xp_spent"}
    for _, counter in ipairs(SHEET_LAYOUT.resource_counters) do counterIds[#counterIds + 1] = counter.id end
    local savedCounters = type(saved.counters) == "table" and saved.counters or {}
    for _, id in ipairs(counterIds) do
        local value = tonumber(savedCounters[id])
        if value ~= nil then
            state.counters[id] = math.max(0, math.floor(value + 0.5))
        end
    end
    -- Восстанавливаем состояния групп блокировки.
    if type(saved.locks) == "table" then
        for _, group in ipairs(LOCK_GROUPS) do
            state.locks[group.key] = (saved.locks[group.key] == true)
        end
    end

    if type(saved.specSkills) == "table" then
        for i = 1, SPECIALIZATION_COUNT do
            local key = saved.specSkills[tostring(i)]
            if type(key) == "string" and IM_SKILL_BY_KEY[key] ~= nil then
                state.specSkills[tostring(i)] = key
            end
        end
    end

    state.snapshotRevision = math.max(0, math.floor(tonumber(saved.snapshotRevision) or 0))
    state.rollModifier = tonumber(saved.rollModifier) or 0
    state.rollAdvantage = math.max(-3, math.min(3, math.floor(tonumber(saved.rollAdvantage) or 0)))
    state.rollSticky = (saved.rollSticky == true)
    if IMMASTER_MODE ~= true then
        local talentMode = saved.talentAutomationMode
        state.talentAutomationMode = (talentMode == "off" or talentMode == "auto" or talentMode == "ask")
            and talentMode or "ask"
    end
    state.quietMode = (saved.quietMode == true)
    state.chatColorHex = normalizeChatColorHex(saved.chatColorHex)
    state.catalogSources = {AM=not (type(saved.catalogSources)=="table" and saved.catalogSources.AM==false),
        INQ=not (type(saved.catalogSources)=="table" and saved.catalogSources.INQ==false)}
    local lifetime = tonumber(saved.diceLifetime)
    if lifetime ~= nil then state.diceLifetime = lifetime < 0 and -1 or lifetime end
    if IMMASTER_MODE ~= true then
        if type(saved.corruptionTransform)=="table" then
            local d=tonumber(saved.corruptionTransform.die)
            state.corruptionTransform={die=d and d>=1 and d<=10 and d%1==0 and d or nil}
        end
        if type(saved.corruptionExtra)=="table" then
            for _,name in ipairs(saved.corruptionExtra) do
                if type(name)=="string" and IMCorruption.find(name) then table.insert(state.corruptionExtra,name) end
            end
        end
    end
    state.corruptionWarningActive = (saved.corruptionWarningActive == true)
    state.corruptionDecisionPending = (saved.corruptionDecisionPending == true)
    state.corruptionDecisionResolved = (saved.corruptionDecisionResolved == true)
    state.corruptionDecisionNote = type(saved.corruptionDecisionNote) == "string" and saved.corruptionDecisionNote:sub(1, 1200) or ""
    state.lastSessionToken = type(saved.lastSessionToken) == "string" and #saved.lastSessionToken <= 96 and saved.lastSessionToken or ""

    local point = saved.diceSpawnPoint
    if type(point) == "table" and tonumber(point[1]) and tonumber(point[2]) and tonumber(point[3]) then
        state.diceSpawnPoint = {tonumber(point[1]), tonumber(point[2]), tonumber(point[3])}
    end
    if type(saved.linkedSheet2Guid) == "string" then state.linkedSheet2Guid = saved.linkedSheet2Guid end
    if type(saved.sharedCounters) == "table" then
        state.sharedCounters.wounds = tonumber(saved.sharedCounters.wounds)
        state.sharedCounters.woundsLimit = tonumber(saved.sharedCounters.woundsLimit)
        state.sharedCounters.critical_wounds = math.max(0, math.floor(tonumber(saved.sharedCounters.critical_wounds) or 0))
    end

    -- Снимки блоков (см. lockSnap): только строки и только поля своего блока.
    if type(saved.lockSnap) == "table" then
        state.lockSnap = {}
        for key, snap in pairs(saved.lockSnap) do
            local clean = {}
            if type(snap) == "table" then
                for id, value in pairs(snap) do
                    if type(id) == "string" and type(value) == "string" and getTextboxLockGroup(id) == key then clean[id] = value end
                end
            end
            if next(clean) ~= nil then state.lockSnap[key] = clean end
        end
    end

    return state
end

local sendThemedToAll, sendThemedToColor

local function loadState(saved_data)
    if type(saved_data) ~= "string" or saved_data == "" then return newState() end

    local ok, decoded = pcall(function() return JSON.decode(saved_data) end)
    if not ok or type(decoded) ~= "table" then
        sendThemedToAll("IM-лист: сохранение не удалось прочитать; загружен чистый лист.", {1,0.5,0.2})
        return newState()
    end
    local savedVersion = tonumber(decoded.schemaVersion)
    if savedVersion == 24 then
        -- Схема 24 → 25: добавляем пустой talentRuntime, не доверяя
        -- неизвестным остаткам/резервам из старого сохранения.
        local migrated = {}
        for key, value in pairs(decoded) do migrated[key] = value end
        migrated.schemaVersion = 25
        migrated.talentRuntime = nil
        decoded = migrated
        savedVersion = 25
    end
    if savedVersion == 25 then
        -- Схема 25 → 26: добавляем per-character режим талантов.
        -- Отсутствующее или недопустимое значение нормализуется в ask при merge.
        local migrated = {}
        for key, value in pairs(decoded) do migrated[key] = value end
        migrated.schemaVersion = 26
        decoded = migrated
        savedVersion = 26
    end
    if savedVersion ~= SCHEMA_VERSION then
        sendThemedToAll(
            string.format("IM-лист: сохранение схемы [b]%s[/b] не поддерживается (нужна схема [b]%d[/b]); загружен чистый лист.",
                tostring(decoded.schemaVersion), SCHEMA_VERSION),
            {1,0.5,0.2}
        )
        return newState()
    end
    return mergeSavedState(decoded)
end

-- Обработчики вызывают updateSave() как отметку об изменении состояния.
-- JSON не кодируется на каждое нажатие/изменение поля: сериализация выполняется
-- только в момент запроса сохранения Tabletop Simulator — внутри onSave().
local saveDirty = false
-- Признак редактирования нативного поля. Незавершённый ввод XML хранится в IM_S1_Fields.live.
-- Только тогда onSave() обязан забирать живой текст: иначе getInputs() по ~150 полям
-- вызывался бы при каждом снимке сохранения/отмены хода впустую.
local inputEditInProgress = false
-- Реестр UI и синхронизация объявлены до onSave(), чтобы перед сериализацией
-- можно было забрать актуальный текст из нативных Input Tabletop Simulator.
local UI = {buttons = {}, inputs = {}, inputValues = {}, buttonCount = 0, inputCount = 0, missing = {}}
local rebuildInterface = nil
local rollTooltipCache = {}
local rollTooltipQueue = {}
local rollTooltipPending = {}
local rollTooltipRefreshQueued = false
local rollTooltipQueueGeneration = 0
local specializationButtonCache = {}
local lockTransitions = {}
local lastModifierVisualValue = nil
local lastRollOptionVisualState = nil
local cacheInitialRollTooltip
local syncLiveInputValuesToState
local refreshResourceCounterLockVisuals

local sheet2NotifyQueued = false
local notifyLinkedSheet2Changed
local syncPublishedSnapshotRevision
-- Кроме отметки об изменении будит привязанный лист №2 (не чаще раза в кадр).
function updateSave()
    saveDirty = true
    if sheetState ~= nil and sheetState.linkedSheet2Guid ~= nil and sheetState.linkedSheet2Guid ~= "" and not sheet2NotifyQueued then
        sheet2NotifyQueued = true
        Wait.frames(function()
            sheet2NotifyQueued = false
            notifyLinkedSheet2Changed()
        end, 1)
    end
    return true
end

-- Единый формат технических ошибок листа 1.
-- Одинаковая ошибка в одном участке показывается один раз за загрузку скрипта.
local IM_S1_reportedErrors = {}
local function reportSheet1Error(scope, err)
    local scopeText = tostring(scope or "неизвестный участок")
    local errorText = tostring(err or "неизвестная ошибка")
    local key = scopeText .. "\31" .. errorText
    if IM_S1_reportedErrors[key] then return end
    IM_S1_reportedErrors[key] = true
    local message = "[FFA657][b]Ошибка[-][/b] IM · лист 1 · " .. scopeText .. ": " .. errorText
    local ok = pcall(sendThemedToAll, message, {1, 0.4, 0.3})
    if not ok then pcall(log, message, "IM Script Error") end
end

function onSave()
    if disableSave == true then return "" end

    -- Страховка от ситуации, когда игрок ещё не успел снять фокус с поля ввода.
    -- Сначала сохраняем живой текст в sheetState, затем кодируем состояние.
    if IM_S1_Fields.live and next(IM_S1_Fields.live) then
        local ok, err = pcall(IM_S1_Fields.flush)
        if not ok then reportSheet1Error("onSave / XML", err) end
    end
    if inputEditInProgress and syncLiveInputValuesToState ~= nil then
        local syncOk, syncErr = pcall(syncLiveInputValuesToState)
        if not syncOk then
            reportSheet1Error("onSave / синхронизация полей", syncErr)
        end
    end

    if not saveDirty and type(self.script_state) == "string" and self.script_state ~= "" then
        return self.script_state
    end

    local ok, encoded = pcall(function()
        return JSON.encode(sheetState or newState())
    end)
    if not ok then
        reportSheet1Error("onSave / JSON.encode", encoded)
        return ""
    end

    self.script_state = encoded
    saveDirty = false
    return encoded
end

--=====================================================================
-- РЕЕСТР ЭЛЕМЕНТОВ TTS
--=====================================================================
-- TTS адресует кнопки и поля ввода порядковыми номерами (с нуля) в порядке создания.
-- Каждый элемент создаётся через эти функции: номер присваивается в момент создания,
-- а обращаются к элементу по строковому ключу («roll:tot_melee», «display:cur_str»,
-- «resource_counter_value:solars», «xp_current», «xp_spent»), поэтому новая кнопка ничего не сдвигает.
-- resetUI() обнуляет реестр перед полной пересборкой интерфейса.
local function resetUI()
    UI = {buttons = {}, inputs = {}, inputValues = {}, buttonCount = 0, inputCount = 0, missing = {}}
    rollTooltipCache = {}
    rollTooltipQueue = {}
    rollTooltipPending = {}
    rollTooltipRefreshQueued = false
    rollTooltipQueueGeneration = rollTooltipQueueGeneration + 1
    specializationButtonCache = {}
    lockTransitions = {}
    lastModifierVisualValue = nil
    lastRollOptionVisualState = nil
    pcall(function() self.clearButtons() end)
    pcall(function() self.clearInputs() end)
end

local function createRegisteredButton(key, params)
    assert(UI.buttons[key] == nil, "повторный ключ кнопки: " .. tostring(key))
    self.createButton(params)
    UI.buttons[key] = UI.buttonCount
    UI.buttonCount = UI.buttonCount + 1
end

local function createRegisteredInput(key, params)
    assert(UI.inputs[key] == nil, "повторный ключ поля: " .. tostring(key))
    self.createInput(params)
    UI.inputs[key] = UI.inputCount
    UI.inputValues[key] = tostring(params.value == nil and "" or params.value)
    UI.inputCount = UI.inputCount + 1
end

-- Диагностика реального UI: зарегистрированные значения сравниваются с тем,
-- что сам объект TTS возвращает через getButtons()/getInputs(). Не вызывается в горячем пути.
local function countUIEntries(value)
    if type(value) ~= "table" then return nil end
    local count = 0
    for _ in pairs(value) do count = count + 1 end
    return count
end

function IM_S1_getUIStats()
    local stats = {
        registeredButtons = UI.buttonCount,
        registeredInputs = UI.inputCount,
        nativeButtons = nil,
        nativeInputs = nil,
    }
    local buttonsOk, buttons = pcall(function() return self.getButtons() end)
    if buttonsOk then stats.nativeButtons = countUIEntries(buttons) end
    local inputsOk, inputs = pcall(function() return self.getInputs() end)
    if inputsOk then stats.nativeInputs = countUIEntries(inputs) end
    pcall(function() self.setVar("IM_S1_UI_STATS", stats) end)
    return stats
end

-- Read-only diagnostic snapshot used by the unified Master to collect the
-- first UI registry warning from a live TTS session. No controls are created.
function IM_S1_getUIDiagnostics()
    local missingKeys, registryErrors = {}, {}
    for key in pairs(UI.missing or {}) do missingKeys[#missingKeys + 1] = tostring(key) end
    table.sort(missingKeys)
    for key in pairs(IM_S1_reportedErrors or {}) do
        local splitAt = string.find(key, "\31", 1, true)
        local scope = splitAt and string.sub(key, 1, splitAt - 1) or "unknown"
        if scope == "реестр UI" then
            registryErrors[#registryErrors + 1] = {
                scope = scope,
                error = splitAt and string.sub(key, splitAt + 1) or key,
            }
        end
    end
    table.sort(registryErrors, function(a, b) return a.error < b.error end)
    local nativeButtons, nativeInputs
    local nativeButtonsError, nativeInputsError
    local buttonsOk, buttons = pcall(function() return self.getButtons() end)
    if buttonsOk then nativeButtons = countUIEntries(buttons) else nativeButtonsError = tostring(buttons) end
    local inputsOk, inputs = pcall(function() return self.getInputs() end)
    if inputsOk then nativeInputs = countUIEntries(inputs) else nativeInputsError = tostring(inputs) end
    return {
        registeredButtons = UI.buttonCount,
        registeredInputs = UI.inputCount,
        nativeButtons = nativeButtons,
        nativeInputs = nativeInputs,
        nativeButtonsError = nativeButtonsError,
        nativeInputsError = nativeInputsError,
        missingKeys = missingKeys,
        registryErrors = registryErrors,
        reportedErrorCount = (function() local n = 0; for _ in pairs(IM_S1_reportedErrors or {}) do n = n + 1 end; return n end)(),
    }
end

local function reportMissingElement(kind, key)
    if UI.missing[key] then return end
    UI.missing[key] = true
    reportSheet1Error("реестр UI", "не найден элемент «" .. tostring(key) .. "» (" .. kind .. ")")
end

-- Изменяет кнопку по ключу. Возвращает true, если изменение выполнено.
function editButtonByKey(key, params)
    local index = UI.buttons[key]
    if index == nil then
        reportMissingElement("кнопка", key)
        return false
    end
    if type(params) ~= "table" then
        reportSheet1Error("editButtonByKey " .. tostring(key), "параметры кнопки должны быть таблицей")
        return false
    end
    params.index = index
    local ok, err = pcall(self.editButton, params)
    if not ok then reportSheet1Error("editButtonByKey " .. tostring(key), err) end
    return ok
end

-- Физический List1. В реестре числовые индексы принадлежат TTS, строковые — XML.
IM_S1_Fields = {}
do
    local X = IM_S1_Fields
    local function units(v) return tostring(math.floor(v * 5 / 24 + 0.5)) end
    local function addField(children, i, data, group)
        local id = "imS1_" .. data.id
        local locked = sheetState.locks[group] == true
        local a = {id=id, rectAlignment="MiddleCenter",
            offsetXY=string.format("%.0f %.0f",data.pos[1]*1000,-data.pos[3]*1000),
            width=units(data.width), height=units(data.font_size*data.rows+24), fontSize=units(data.font_size),
            alignment=data.alignment==1 and "MiddleLeft" or data.alignment==3 and "MiddleRight" or "MiddleCenter",
            text=tostring(sheetState.values[data.id] or ""), readOnly=tostring(locked),
            lineType="SingleLine", color="#FFFFFF", colors="#FFFFFF|#FFFFFF|#FFFFFF|#FFFFFF",
            textColor=locked and "#00000000" or "#000000", caretWidth=locked and "0" or "1",
            tooltip=getTextboxTooltip(data), onValueChanged="IM_S1_textChanged", onEndEdit="IM_S1_textEnd"}
        local overlay = {id=id.."Text",text=a.text,active=tostring(locked),color="#000000",
            fontSize=a.fontSize,alignment=a.alignment,rectAlignment=a.rectAlignment,offsetXY=a.offsetXY,
            width=a.width,height=a.height,raycastTarget="false",richText="false"}
        children[#children+1] = {tag="InputField",attributes=a}
        children[#children+1] = {tag="Text",attributes=overlay}
        X.fields[id] = {index=i, key="textbox:"..data.id, group=group, input=a, overlay=overlay}
    end

    function X.mount()
        X.fields, X.tree, X.prompt, X.live = {}, nil, nil, {}
        if IMMASTER_MODE == true or not self.UI or not self.UI.setXmlTable then return end
        local tree, children = {}, {}
        local ok, err = pcall(function()
            for _, node in ipairs(self.UI.getXmlTable() or {}) do
                local id = node.attributes and node.attributes.id
                if id ~= "imS1Fields" and id ~= "talent_prompt_root" then tree[#tree+1] = node end
            end
            for i, data in ipairs(SHEET_LAYOUT.textbox) do
                local group = getTextboxLockGroup(data.id)
                if group=="character_traits" or group=="talents" or group=="mutations" or group=="factions" or data.id:match("^spec_name_%d+$") then
                    addField(children, i, data, group)
                end
            end
            tree[#tree+1] = {tag="Panel",attributes={id="imS1Fields",width="4000",height="4000",
                rotation="0 0 180",color="#00000000",raycastTarget="false",position="0 0 -5.6",scale="0.1 0.1 1"},
                children=children}
            assert(self.UI.setXmlTable(tree)~=false,"setXmlTable failed")
        end)
        if not ok then
            X.fields = {}
            if tree[#tree] and tree[#tree].children==children then
                tree[#tree]=nil
                pcall(function() self.UI.setXmlTable(tree) end)
            end
            reportSheet1Error("List1 XML / native fallback", err)
            return
        end
        X.tree = tree
        for id, field in pairs(X.fields) do
            UI.inputs[field.key], UI.inputValues[field.key] = id, field.input.text
        end
    end

    -- Обновляем также описание в памяти. Диалог талантов использует это же дерево.
    local function attr(node, key, value)
        value = tostring(value)
        assert(self.UI.setAttribute(node.id,key,value)~=false,"XML attribute "..key)
        node[key] = value
    end
    function X.edit(params)
        if type(params.index)=="number" then return self.editInput(params) end
        local field = assert(X.fields[params.index])
        if params.value~=nil then
            X.live[params.index] = nil
            attr(field.input,"text",params.value)
            X.live[params.index] = nil -- setAttribute может синхронно вызвать onValueChanged
            attr(field.overlay,"text",params.value)
            local data = SHEET_LAYOUT.textbox[field.index]
            if field.group=="mutations" or data.id:match("^talent_") then attr(field.input,"tooltip",getTextboxTooltip(data, params.value)) end
        end
        if params.rotation then
            local locked = params.scale[1]<0
            attr(field.input,"readOnly",locked)
            attr(field.input,"textColor",locked and "#00000000" or "#000000")
            attr(field.input,"caretWidth",locked and "0" or "1")
            attr(field.overlay,"active",locked)
        end
    end
    local function editable(id)
        local field = X.fields and X.fields[id]
        if field and not lockTransitions[field.group] and not sheetState.locks[field.group] then return field end
    end
    function IM_S1_textChanged(player, value, id)
        local field = editable(id)
        if not field then return end
        value = tostring(value or "")
        if value==UI.inputValues[field.key] then X.live[id]=nil; return end
        X.live[id] = {value=value, color=player and player.color}
    end
    function IM_S1_textEnd(player, value, id)
        local field = editable(id)
        local live = field and X.live[id]
        if not live or live.value~=tostring(value or "") then return end
        X.live[id] = nil
        field.input.text = live.value
        local nativeEditing = inputEditInProgress
        click_textbox(field.index,live.value,false,live.color)
        inputEditInProgress = nativeEditing
        local data = SHEET_LAYOUT.textbox[field.index]
        if field.group=="mutations" or data.id:match("^talent_") then attr(field.input,"tooltip",getTextboxTooltip(data)) end
        -- Скрытый слой обновляем после записи значения и возможного автозаполнения.
        if field.overlay.text~=field.input.text then attr(field.overlay,"text",field.input.text) end
    end
    function X.flush()
        for id, live in pairs(X.live or {}) do IM_S1_textEnd(nil,live.value,id) end
    end
    function X.showPrompt(node)
        if not node and not X.prompt then return end
        X.flush()
        local tree = X.tree or {}
        if X.prompt then tree[#tree]=nil end
        X.prompt = node
        if node then tree[#tree+1]=node end
        return self.UI.setXmlTable(tree)
    end
end

function editInputByKey(key, value)
    local index = UI.inputs[key]
    if index == nil then
        reportMissingElement("поле", key)
        return false
    end

    local normalized = tostring(value == nil and "" or value)
    if UI.inputValues[key] == normalized then return true end

    local ok = pcall(function() IM_S1_Fields.edit({index = index, value = normalized}) end)
    if ok then UI.inputValues[key] = normalized end
    return ok
end

-- Меняет цвет фона поля по ключу (только при смене цвета).
function editInputColorByKey(key, color)
    local index = UI.inputs[key]
    if index == nil or type(color) ~= "table" then return false end
    UI.inputColors = UI.inputColors or {}
    local signature = tostring(color[1]) .. "," .. tostring(color[2]) .. "," .. tostring(color[3])
    if UI.inputColors[key] == signature then return true end
    local ok = pcall(function() self.editInput({index = index, color = color}) end)
    if ok then UI.inputColors[key] = signature end
    return ok
end

-- Число символов строки: в TTS (MoonSharp) строка — набор символов, в обычном Lua — байты UTF-8.
IM_STR_IS_BYTES = (#"я" == 2)
function textCharCount(text)
    text = tostring(text or "")
    if not IM_STR_IS_BYTES then return #text end
    local _, continuation = text:gsub("[\128-\191]", "")
    return #text - continuation
end

-- Размер шрифта кнопки по длине подписи: на ширине 1200 при размере 170 помещается 12 букв,
-- то есть одна буква занимает около 0.588 размера шрифта. Короткие подписи — максимум.
function fitFontSize(text, width, maxSize, minSize)
    local count = math.max(1, textCharCount(text))
    local size = math.floor(width / (count * 0.588))
    return math.max(minSize or 90, math.min(maxSize, size))
end

-- Считывает фактические значения существующих Input перед изменением их
-- трансформации или сохранением. Это страховка на случай, если игрок нажал
-- чекбокс сразу после ввода. Уже заблокированные поля не используются
-- как источник данных.
syncLiveInputValuesToState = function()
    if sheetState == nil or type(sheetState.values) ~= "table" then return false end

    IM_S1_Fields.flush()
    local ok, inputs = pcall(function() return self.getInputs() end)
    if not ok or type(inputs) ~= "table" then return false end

    local byIndex = {}
    for ordinal, input in ipairs(inputs) do
        if type(input) == "table" then
            local index = tonumber(input.index)
            if index == nil then index = ordinal - 1 end
            byIndex[index] = input
        end
    end

    local changed = false
    for fieldIndex, field in ipairs(SHEET_LAYOUT.textbox) do
        local key = "textbox:" .. field.id
        local index = UI.inputs[key]
        local input = index ~= nil and byIndex[index] or nil
        if input ~= nil then
            local liveValue = input.value
            if liveValue == nil then liveValue = input.text end
            if type(liveValue) == "string" then
                local groupKey = getTextboxLockGroup(field.id)
                local currentlyLocked = groupKey ~= nil
                    and sheetState.locks ~= nil
                    and sheetState.locks[groupKey] == true
                if not currentlyLocked and sheetState.values[field.id] ~= liveValue then
                    -- Тот же путь, что и при обычном завершении ввода: проверка числа,
                    -- откат при ошибке, пересчёт зависимых значений и сохранение.
                    click_textbox(fieldIndex, liveValue, false)
                    changed = true
                end
            end
        end
    end

    if changed then updateSave() end
    return changed
end

-- Принудительно возвращает значение Input, если обход физической блокировки всё же произошёл.
-- Не использует кэш editInputByKey(): при обходе поле уже могло визуально
-- принять другой текст, хотя кэш хранит старое значение.
local function forceRestoreInputValue(id, previousValue)
    local key = "textbox:" .. tostring(id)
    local restoreValue = tostring(previousValue == nil and "" or previousValue)
    Wait.frames(function()
        local index = UI.inputs[key]
        if index == nil then return end
        local ok, err = pcall(function()
            IM_S1_Fields.edit({index = index, value = restoreValue})
        end)
        if ok then
            UI.inputValues[key] = restoreValue
        else
            reportSheet1Error("восстановление заблокированного поля " .. tostring(id), err)
        end
    end, 1)
end

--=====================================================================
-- НОРМАЛИЗАЦИЯ ЧИСЛОВЫХ ПОЛЕЙ
--=====================================================================

-- Единая функция для всех Advances: целое число улучшений >= 0.
-- Вес одного улучшения зависит от типа: характеристика +1, умение +5.
local function normalizeAdvances(value)
    local numeric = tonumber(value)
    if numeric == nil then numeric = 0 end
    numeric = math.max(0, math.floor(numeric + 0.5))
    return numeric
end

-- Возвращает число из textbox или nil для реально пустого поля.
local function getNumericTextboxValue(id)
    local value = getTextboxValueById(id)
    if value == nil or tostring(value):match("^%s*$") then
        return nil
    end
    return tonumber(value)
end

local function normalizeIntegerInput(value, allowBlank)
    local raw = tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if raw == "" and allowBlank then return "" end
    local numeric = tonumber(raw)
    if numeric == nil then return nil end
    return tostring(math.floor(numeric + 0.5))
end

-- Для продвижений принимаем только целые неотрицательные значения.
-- Пустая строка трактуется как 0, но произвольный текст не затирает прошлое значение.
local function normalizeAdvancementInput(value)
    local raw = tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if raw == "" then return "0" end
    local numeric = tonumber(raw)
    if numeric == nil or numeric ~= math.floor(numeric) or numeric < 0 then
        return nil
    end
    return tostring(math.floor(numeric))
end

local function getPlayerObject(playerColor)
    if type(playerColor) ~= "string" or playerColor == "" then return nil end
    local ok, player = pcall(function() return Player[playerColor] end)
    return ok and player or nil
end

function notifyPlayerOrAll(message, playerColor, messageColor)
    local player = getPlayerObject(playerColor)
    if player ~= nil then
        pcall(function() sendThemedToColor(message, playerColor, messageColor or {1,1,1}) end)
    else
        sendThemedToAll(message, messageColor or {1,1,1})
    end
end

-- Тихий режим (sheetState.quietMode; пункт ПКМ → «Настройки…» → «Отключить оповещения»).
-- Все сообщения листа делятся на два класса:
--   ОБЯЗАТЕЛЬНЫЕ — printToAll / printToColor / notifyPlayerOrAll. Выводятся всегда: результаты
--     бросков, ошибки, отказы («заблокировано», «недостаточно опыта», «цель не задана») и ответы
--     на прямой запрос («справка», «показать значение»). Без них клик выглядел бы как поломка.
--   НЕОБЯЗАТЕЛЬНЫЕ — printInfoToAll / printInfoToColor / notifyInfo. Подтверждения действий,
--     предупреждения и автокоррекции, то есть то, что и так видно на самом листе. В тихом
--     режиме не выводятся.
-- Новое сообщение относим к необязательным, только если без него игрок не теряет ничего важного.
function isQuietMode()
    return sheetState ~= nil and sheetState.quietMode == true
end

function printInfoToAll(message, messageColor)
    if isQuietMode() then return end
    sendThemedToAll(message, messageColor)
end

function printInfoToColor(message, playerColor, messageColor)
    if isQuietMode() then return end
    sendThemedToColor(message, playerColor, messageColor)
end

function notifyInfo(message, playerColor, messageColor)
    if isQuietMode() then return end
    notifyPlayerOrAll(message, playerColor, messageColor)
end

-- Сохраняет введённое значение и обновляет все зависимые вычисления.
-- TTS вызывает обработчик на каждый введённый символ (selected = true) и один раз при выходе
-- из поля (selected = false): значение разбираем и сохраняем только в конце ввода.
function click_textbox(i, value, selected, playerColor)
    if selected ~= false then
        if selected == true then inputEditInProgress = true end
        return
    end
    inputEditInProgress = false
    local field = SHEET_LAYOUT.textbox[i]
    if field == nil then return end

    local id = field.id
    local previous = sheetState.values[id]

    -- Страховка для любой заблокированной группы: даже если физическую
    -- защиту удалось обойти, введённый текст не попадает в sheetState.
    local lockGroup = getTextboxLockGroup(id)
    if lockGroup ~= nil and (lockTransitions[lockGroup] == true
        or (sheetState.locks ~= nil and sheetState.locks[lockGroup] == true)) then
        forceRestoreInputValue(id, previous)
        return
    end

    local rawValue = tostring(value == nil and "" or value)
    local normalizedValue = rawValue

    if id:match("^adv_") ~= nil or id:match("^spec_adv_%d+$") ~= nil then
        local normalized = normalizeAdvancementInput(rawValue)
        if normalized == nil then
            notifyPlayerOrAll(
                "IM-лист: продвижение должно быть целым неотрицательным числом. Прежнее значение восстановлено.",
                playerColor, {1,0.4,0.3}
            )
            normalizedValue = tostring(previous or "0")
        else
            normalizedValue = normalized
        end
    elseif id:match("^start_") ~= nil then
        local normalized = normalizeIntegerInput(rawValue, true)
        if normalized == nil then
            notifyPlayerOrAll(
                "IM-лист: характеристика должна быть целым числом либо пустым полем. Прежнее значение восстановлено.",
                playerColor, {1,0.4,0.3}
            )
            normalizedValue = tostring(previous or "")
        else
            normalizedValue = normalized
        end
    elseif id == "fate_current" or id == "fate_total" then
        local normalized = normalizeIntegerInput(rawValue, false)
        if normalized == nil or (tonumber(normalized) or -1) < 0 then
            notifyPlayerOrAll(
                "IM-лист: здесь нужно указать целое неотрицательное число. Прежнее значение восстановлено.",
                playerColor, {1,0.4,0.3}
            )
            normalizedValue = tostring(previous or "0")
        else
            normalizedValue = normalized
        end
    end

    -- Current не может превышать Total. При уменьшении Total Current
    -- автоматически приводится к новому пределу.
    if id == "fate_current" then
        local total = math.max(0, math.floor(tonumber(getTextboxValueById("fate_total")) or 0))
        if (tonumber(normalizedValue) or 0) > total then
            notifyInfo("«Текущие» очки Судьбы не могут превышать «Всего». Значение ограничено общим запасом.", playerColor, {1,0.7,0.3})
            normalizedValue = tostring(total)
        end
    elseif id == "fate_total" then
        local current = math.max(0, math.floor(tonumber(getTextboxValueById("fate_current")) or 0))
        local total = math.max(0, math.floor(tonumber(normalizedValue) or 0))
        if current > total then
            sheetState.values.fate_current = tostring(total)
            editInputByKey("textbox:fate_current", tostring(total))
            notifyInfo("«Текущие» очки Судьбы уменьшены до нового значения «Всего».", playerColor, {1,0.8,0.4})
        end
    end

    -- Поле уже содержит введённый игроком текст. editInput нужен только для
    -- нормализации/отката; обычный ввод синхронизирует кэш без вызова TTS.
    local inputKey = "textbox:" .. id
    if UI.inputValues ~= nil then UI.inputValues[inputKey] = rawValue end
    if rawValue ~= normalizedValue then
        editInputByKey(inputKey, normalizedValue)
    elseif UI.inputValues ~= nil then
        UI.inputValues[inputKey] = normalizedValue
    end

    if previous == normalizedValue then return end

    sheetState.values[id] = normalizedValue
    if IMTalent.refreshForField ~= nil then
        IMTalent.refreshForField(id)
    end
    updateAllCalculations(id)
    warnAdvanceLimits(id, playerColor)
    local talentRow = id:match("^talent_name_(%d+)$")
    if talentRow ~= nil and IMTalent.notifyRequirements ~= nil then
        IMTalent.notifyRequirements(tonumber(talentRow), playerColor)
    end

    -- После ручной правки Судьбы показываем баланс в чате.
    if id == "fate_current" or id == "fate_total" then
        printFateBalance(playerColor)
    end
    updateSave()
end



--=====================================================================
-- ОБЩИЕ ВСПОМОГАТЕЛЬНЫЕ ФУНКЦИИ
--=====================================================================

-- Обновляющая функция кнопки «Свободно» объявлена заранее для публичного API счётчика xp_current.
local updateXpCurrentButton

-- Значение по стабильному id (nil для неизвестного id). xp_current — виртуальный id счётчика, не Input.
function getTextboxValueById(id)
    if id == nil or sheetState == nil then return nil end
    if id == "xp_current" then return tostring(tonumber(sheetState.counters.xp_current) or 0) end
    return sheetState.values[id]
end

function setTextboxValueById(id, value)
    if id == "xp_current" then
        local raw = tostring(value == nil and "" or value):match("^%s*(.-)%s*$") or ""
        local numeric = raw == "" and 0 or tonumber(raw)
        if numeric == nil or numeric ~= math.floor(numeric) or numeric < 0 then return false end
        numeric = math.floor(numeric)
        if (tonumber(sheetState.counters.xp_current) or 0) == numeric then return false end
        sheetState.counters.xp_current = numeric
        if updateXpCurrentButton ~= nil then updateXpCurrentButton() end
        updateSave()
        return true
    end
    if SHEET_INDEX.textbox[id] == nil then return false end
    local normalized = tostring(value == nil and "" or value)
    if sheetState.values[id] == normalized then return false end
    sheetState.values[id] = normalized
    editInputByKey("textbox:" .. id, normalized)
    if IMCorruption.isField(id) then updateAllCalculations(id) end
    if IMTalent.refreshForField ~= nil then
        IMTalent.refreshForField(id)
    end
    updateSave()
    return true
end

-- Вычисляемое значение (Current/Total) по id.
function getDisplayValueById(id)
    if id == nil then return nil end
    return displayValues[id]
end

function getMessageColor()
    local hex = sheetState ~= nil and normalizeChatColorHex(sheetState.chatColorHex) or nil
    if hex ~= nil then
        return {
            r = tonumber(hex:sub(1, 2), 16) / 255,
            g = tonumber(hex:sub(3, 4), 16) / 255,
            b = tonumber(hex:sub(5, 6), 16) / 255,
        }
    end

    -- Если пользовательский цвет не задан, сохраняем прежнее поведение.
    local ok, color = pcall(function() return self.getColorTint() end)
    if ok and color ~= nil then return color end
    return {r=1, g=1, b=1}
end

-- Окно настройки цвета сообщений. Пустая строка сбрасывает выбор к цвету объекта.
function showChatColorDialog(playerColor)
    local player = getPlayerObject(playerColor)
    if player == nil then return end

    player.showInputDialog(
        "Введите HEX-код цвета сообщений (например D4AF37 или #D4AF37). Пустое поле — использовать цвет самого листа.",
        tostring(sheetState.chatColorHex or ""),
        function(textValue, callbackColor)
            if textValue == nil then return end
            local recipient = callbackColor or playerColor
            local entered = tostring(textValue):match("^%s*(.-)%s*$") or ""

            if entered == "" then
                sheetState.chatColorHex = nil
                updateSave()
                createDiceSpawnContextMenu()
                sendThemedToColor(
                    "Пользовательский цвет сообщений сброшен. Теперь используется цвет объекта-листа.",
                    recipient, getMessageColor()
                )
                return
            end

            local normalized = normalizeChatColorHex(entered)
            if normalized == nil then
                sendThemedToColor(
                    "Неверный HEX-код. Введите ровно 6 шестнадцатеричных символов, например D4AF37 или #D4AF37.",
                    recipient, {1,0.4,0.3}
                )
                return
            end

            sheetState.chatColorHex = normalized
            updateSave()
            createDiceSpawnContextMenu()
            sendThemedToColor(
                "Цвет сообщений установлен: #" .. normalized .. ".",
                recipient, getMessageColor()
            )
        end
    )
end

function getCharacterName()
    local name = getTextboxValueById("name")

    if name == nil or name == "" then
        name = self.getName()
        if name == nil or name == "" then name = "Безымянный" end
    end

    return name
end

--=====================================================================
-- ОФОРМЛЕНИЕ СООБЩЕНИЙ В ЧАТ
--=====================================================================
-- Единый красивый заголовок для всех бросков: имя персонажа, подсвеченное
-- цветом листа, плюс ник игрока, который нажал кнопку — цветом его фишки.
-- TTS понимает разметку [b], [i] и [RRGGBB]...[-] прямо в тексте printToAll.

local function colorToHex(color)
    if color == nil then return "FFFFFF" end

    local r = tonumber(color.r) or tonumber(color[1]) or 1
    local g = tonumber(color.g) or tonumber(color[2]) or 1
    local b = tonumber(color.b) or tonumber(color[3]) or 1

    local function clamp255(v)
        v = math.floor(v * 255 + 0.5)
        if v < 0 then v = 0 end
        if v > 255 then v = 255 end
        return v
    end

    return string.format("%02X%02X%02X", clamp255(r), clamp255(g), clamp255(b))
end

-- Единый цвет чата для связанного листа №2. Getter read-only: не меняет состояние.
function IM_API_catalogSources(args)
    local host=IMMASTER_MODE and IMMaster._state.settings or sheetState
    if not host then return {AM=true,INQ=true} end
    host.catalogSources=host.catalogSources or {AM=true,INQ=true}
    if type(args)=="table" and (args.source=="AM" or args.source=="INQ") and type(args.enabled)=="boolean" then
        host.catalogSources[args.source]=args.enabled
        updateSave()
    end
    return {AM=host.catalogSources.AM~=false,INQ=host.catalogSources.INQ~=false}
end

function IM_API_getMessageColor()
    -- `custom` отличает явный пользовательский HEX от резервного цвета tint.
    -- Поля ok/hex сохранены для совместимости со старым List2 и Master.
    return {
        ok = true,
        hex = colorToHex(getMessageColor()),
        custom = normalizeChatColorHex(sheetState and sheetState.chatColorHex) ~= nil,
    }
end

local function withBaseMessageColor(message)
    local hex = colorToHex(getMessageColor())
    local text = tostring(message == nil and "" or message)
    text = text:gsub("%[C9D1D9%]", "[" .. hex .. "]")
    text = text:gsub("%[B7C9D6%]", "[" .. hex .. "]")
    text = text:gsub("%[D6F0FF%]", "[" .. hex .. "]")
    text = text:gsub("%[E6EDF3%]", "[" .. hex .. "]")
    -- Базовый цвет задаётся tint-аргументом TTS. Не оборачиваем весь текст
    -- дополнительным [HEX]...[-], чтобы вложенные semantic-теги корректно сбрасывались.
    return text
end

-- Системные оповещения: золотой по умолчанию (или смысловой цвет вызывающего кода) и маркер «▸».
-- Сообщения, где вызывающий код передал цвет листа (getMessageColor()), — действия:
-- они остаются цвета листа, маркер им ставит заголовок броска.
SYSTEM_GOLD = {1, 0.8, 0.4}
SYSTEM_MARKER = "[FFCC66]▸[-] "

function tintChannels(tint)
    if type(tint) ~= "table" then return nil end
    local r, g, b = tint.r or tint[1], tint.g or tint[2], tint.b or tint[3]
    r, g, b = tonumber(r), tonumber(g), tonumber(b)
    if r == nil or g == nil or b == nil then return nil end
    return r, g, b
end

function isSheetTint(tint)
    local r, g, b = tintChannels(tint)
    local sr, sg, sb = tintChannels(getMessageColor())
    if r == nil or sr == nil then return false end
    return math.abs(r - sr) < 0.01 and math.abs(g - sg) < 0.01 and math.abs(b - sb) < 0.01
end

function systemTint(tint)
    local r, g, b = tintChannels(tint)
    if r == nil or (r >= 0.99 and g >= 0.99 and b >= 0.99) then return SYSTEM_GOLD end
    return {r, g, b}
end

function withSystemMarker(message)
    local text = withBaseMessageColor(message)
    if text:find("▸", 1, true) ~= nil then return text end
    return SYSTEM_MARKER .. text
end

sendThemedToAll = function(message, tint)
    if tint ~= nil and isSheetTint(tint) then
        return printToAll(withBaseMessageColor(message), getMessageColor())
    end
    return printToAll(withSystemMarker(message), systemTint(tint))
end

sendThemedToColor = function(message, playerColor, tint)
    if tint ~= nil and isSheetTint(tint) then
        return printToColor(withBaseMessageColor(message), playerColor, getMessageColor())
    end
    return printToColor(withSystemMarker(message), playerColor, systemTint(tint))
end

-- Ник игрока, нажавшего кнопку, и цвет его фишки. player_color — строковый
-- идентификатор цвета игрока, передаваемый TTS вторым аргументом click_function
-- (например "Blue"). Player[player_color].color не является RGB-таблицей,
-- поэтому преобразуем идентификатор через штатную stringColorToRGB().
local function getPlayerLabel(player_color)
    if type(player_color) ~= "string" or player_color == "" then return nil, nil end

    local player = getPlayerObject(player_color)
    if player == nil then return nil, nil end

    local nick = player.steam_name
    if nick == nil or nick == "" then nick = player_color end

    local playerRGB = nil

    -- Официальный TTS helper: Player Color string -> RGB Color table.
    local rgbOk, rgb = pcall(function() return stringColorToRGB(player_color) end)
    if rgbOk and type(rgb) == "table" then
        playerRGB = rgb
    end

    -- Запасной вариант для окружений/версий, где доступен класс Color.
    if playerRGB == nil and Color ~= nil then
        local colorOk, colorValue = pcall(function() return Color.fromString(player_color) end)
        if colorOk and type(colorValue) == "table" then
            playerRGB = colorValue
        end
    end

    -- Дополнительная совместимость, если player.color в конкретной среде — RGB-таблица.
    if playerRGB == nil then
        local propertyOk, propertyColor = pcall(function() return player.color end)
        if propertyOk and type(propertyColor) == "table" then
            playerRGB = propertyColor
        end
    end

    local hex = playerRGB ~= nil and colorToHex(playerRGB) or nil
    return nick, hex
end

-- Окрашивает обычный текст пользовательским цветом листа. Явные смысловые
-- цвета (результат кубика, успех/провал, КУ, триумф/фиаско) задаются отдельно.
local function chatText(value)
    return "[" .. colorToHex(getMessageColor()) .. "]" .. tostring(value == nil and "" or value) .. "[-]"
end

-- Общий заголовок сообщения о броске: имя персонажа — цветом листа,
-- ник — цветом фишки игрока, который выполнил бросок.
local function formatRollHeader(player_color)
    local charHex = colorToHex(getMessageColor())
    local header = "[b][" .. charHex .. "]" .. getCharacterName() .. "[-][/b]"

    local nick, nickHex = getPlayerLabel(player_color)
    if nick ~= nil then
        header = header .. " [i][" .. (nickHex or charHex) .. "](" .. nick .. ")[-][/i]"
    end

    -- «▸» открывает каждую ветку сообщения о действии; цвет — фишки игрока.
    return "[" .. (nickHex or "FFCC66") .. "]▸[-] " .. header
end

-- Имя персонажа всегда использует общий цвет текста; цвет игрока применяется
-- только к отдельному нику в заголовках бросков и публичных уведомлений.
local function formatPublicCharacterHeader(player_color)
    local baseHex = colorToHex(getMessageColor())
    local header = "[b][" .. baseHex .. "]" .. getCharacterName() .. "[-][/b]"
    local nick, nickHex = getPlayerLabel(player_color)
    if nick ~= nil then
        header = header .. " [i][" .. (nickHex or baseHex) .. "](" .. nick .. ")[-][/i]"
    end
    return "[" .. (nickHex or "FFCC66") .. "]▸[-] " .. header
end



--=====================================================================
-- ХАРАКТЕРИСТИКИ И НАВЫКИ / ВЫЧИСЛЯЕМЫЕ ПОЛЯ
--=====================================================================

local function findIMSkillByKey(key)
    if key == nil then return nil end
    return IM_SKILL_BY_KEY[key]
end

-- Поиск характеристики по id её полей Start/Advances.
local function findCharacteristicByFieldId(id)
    if id == nil then return nil end
    for _, ch in ipairs(IM_CHARACTERISTICS) do
        if ch.start_id == id or ch.advance_id == id then return ch end
    end
    return nil
end

-- Мягкие предупреждения (без блокировки: ведущий может разрешить исключение).
function warnAdvanceLimits(id, playerColor)
    if id == nil then return end

    local ch = findCharacteristicByFieldId(id)
    if ch ~= nil then
        local current = tonumber(getDisplayValueById(ch.current_id))
        if current ~= nil and current > MAX_CHARACTERISTIC_NORMAL then
            notifyInfo(
                string.format(
                    "IM-лист: «%s» = [b]%d[/b]; у обычного человека предел [b]%d[/b] (стр. 90). Если это исключение, разрешённое ведущим, игнорируйте сообщение.",
                    ch.label, current, MAX_CHARACTERISTIC_NORMAL
                ),
                playerColor, {1,0.8,0.3}
            )
        end
        return
    end

    local what = nil
    local skillKey = id:match("^adv_(.+)$")
    if skillKey ~= nil then
        local skill = findIMSkillByKey(skillKey)
        if skill ~= nil then what = "умение «" .. skill.label .. "»" end
    elseif id:match("^spec_adv_%d+$") then
        what = "специализация №" .. id:match("%d+")
    end
    if what == nil then return end

    local value = tonumber(getTextboxValueById(id)) or 0
    if value > MAX_SKILL_ADVANCES then
        notifyInfo(
            string.format(
                "IM-лист: %s — [b]%d[/b] улучшений; правила допускают не более [b]%d[/b] (стр. 91–92). Если это исключение, разрешённое ведущим, игнорируйте сообщение.",
                what, value, MAX_SKILL_ADVANCES
            ),
            playerColor, {1,0.8,0.3}
        )
    end
end



--=====================================================================
-- СПЕЦИАЛИЗАЦИИ: 10 СТРОК
--=====================================================================

-- Умение, выбранное для специализации в строке i (nil — не выбрано).
local function getSpecSkillKey(i)
    return sheetState.specSkills[tostring(i)]
end

local function setSpecSkillKey(i, key)
    local index = tostring(i)
    if sheetState.specSkills[index] == key then return false end
    sheetState.specSkills[index] = key
    updateSave()
    return true
end

-- Цвет поля улучшения специализации i — цвет материнской характеристики выбранного умения.
function getSpecAdvFieldColor(i)
    local skill = findIMSkillByKey(getSpecSkillKey(i))
    if skill == nil then return nil end
    local key = tostring(skill.characteristic_id):match("^cur_(%a+)$")
    return key ~= nil and IM_CHAR_COLORS[key] or nil
end

function updateSpecializationButton(i)
    local skill = findIMSkillByKey(getSpecSkillKey(i))
    local label = skill and skill.label or "Выбрать"
    local tooltip = skill
        and ("Навык специализации: " .. skill.label)
        or "Нажмите, чтобы выбрать навык специализации"
    local signature = label .. "\31" .. tooltip
    if specializationButtonCache[i] == signature then return false end
    specializationButtonCache[i] = signature

    editButtonByKey("spec_select:" .. i, {
        label = label,
        font_size = fitFontSize(label, 1200, 170, 90),
        color = buttonColor,
        font_color = buttonFontColor,
        tooltip = tooltip,
    })
    local color=getSpecAdvFieldColor(i) or buttonColor
    editInputColorByKey("textbox:spec_adv_" .. i, color)
    editButtonByKey("spec_roll:" .. i, {color=color})
    return true
end

function click_specialization(i, playerColor)
    if SHEET_LAYOUT.specialization[i] == nil then return end
    if sheetState.locks ~= nil and sheetState.locks.skills_specializations == true then
        notifyPlayerOrAll("Навыки и специализации заблокированы для редактирования.", playerColor, {1,0.8,0.3})
        return
    end

    local options = {"— Не выбрано —"}
    local skillIndexByOption = {}
    local currentIndex = 1
    local currentKey = getSpecSkillKey(i)

    for _, skill in ipairs(IM_SKILL_TOTALS) do
        table.insert(options, skill.label)
        skillIndexByOption[#options] = skill.key
        if skill.key == currentKey then
            currentIndex = #options
        end
    end

    local player = getPlayerObject(playerColor)
    if player == nil then
        notifyPlayerOrAll("Не удалось открыть список навыков специализации: игрок не определён.", playerColor, {1,0.4,0.3})
        return
    end
    player.showOptionsDialog(
        "Специализация " .. tostring(i) .. " — выбрать навык",
        options,
        currentIndex,
        function(selectedText, selectedIndex)
            -- Блокировка могла быть включена, пока диалог выбора был открыт.
            if sheetState.locks ~= nil and sheetState.locks.skills_specializations == true then
                notifyPlayerOrAll("Навыки и специализации уже заблокированы; выбор не применён.", playerColor, {1,0.8,0.3})
                return
            end
            local selectedKey = skillIndexByOption[selectedIndex]
            if getSpecSkillKey(i) == selectedKey then return end
            setSpecSkillKey(i, selectedKey)

            -- Выбор навыка влияет только на Total этой специализации.
            updateSpecializationButton(i)
            updateAllCalculations("spec_skill_" .. tostring(i))
        end
    )
end

-- Отдельная проверка специализации для каждой строки.
-- ЛКМ бросает сразу; альтернативный клик открывает системный выбор условия.
function click_specialization_roll(i, player_color, alt_click)
    local skill = findIMSkillByKey(getSpecSkillKey(i))
    local name = tostring(getTextboxValueById("spec_name_" .. i) or "")
    name = name:gsub("^%s+", ""):gsub("%s+$", "")

    if name == "" then
        notifyPlayerOrAll("Сначала введите название специализации в этой строке.", player_color, {1,0.8,0.3})
        return
    end
    if skill == nil then
        notifyPlayerOrAll("Сначала выберите базовый навык для этой специализации.", player_color, {1,0.8,0.3})
        return
    end

    local label = "Специализация: " .. name .. " (" .. skill.label .. ")"
    -- В чате вся специализация — цвета материнской характеристики выбранного умения.
    IM_ROLL_TITLE_HEX[label] = getCharacteristicHex(tostring(skill.characteristic_id):match("^cur_(%a+)$"))
    local targetId = "spec_total_" .. i
    local normalizedSpec = name:lower()
    local opts = {combat = (skill.key == "melee" or skill.key == "ranged"), skill = skill.key,
        specialization = name,
        vision = normalizedSpec:find("зрение",1,true) ~= nil or normalizedSpec:find("прицел",1,true) ~= nil,
        hearing = normalizedSpec:find("слух",1,true) ~= nil,
        meleeAttack = skill.key == "melee", rangedAttack = skill.key == "ranged"}
    local function rollNow(callbackColor)
        performPercentileTest(label, targetId, callbackColor or player_color, opts)
    end

    if alt_click then
        showPercentileConditionDialog(player_color, rollNow, targetId, label)
    else
        rollNow(player_color)
    end
end

function createSpecializationSelectors()
    for i, slot in ipairs(SHEET_LAYOUT.specialization) do
        local funcName = "specialization" .. i
        self.setVar(funcName, function(_, playerColor) click_specialization(i, playerColor) end)

        local skill = findIMSkillByKey(getSpecSkillKey(i))
        local label = skill and skill.label or "Выбрать"
        local tooltip = skill and ("Навык специализации: "..skill.label)
            or "Нажмите, чтобы выбрать навык специализации"
        specializationButtonCache[i] = label .. "\31" .. tooltip

        createRegisteredButton("spec_select:" .. i, {
            click_function = funcName,
            function_owner = self,
            label = label,
            position = slot.select_pos,
            scale = buttonScale,
            width = 1200,
            height = 300,
            font_size = fitFontSize(label, 1200, 170, 90),
            color = buttonColor,
            font_color = buttonFontColor,
            tooltip = tooltip,
        })
    end
end

-- Кнопки d100 располагаются слева от каждой строки специализации.
function createSpecializationRollControls()
    for i, slot in ipairs(SHEET_LAYOUT.specialization) do
        local funcName = "specializationRoll" .. i
        self.setVar(funcName, function(_, playerColor, altClick) click_specialization_roll(i, playerColor, altClick) end)
        local rollData = {target_id = "spec_total_" .. i}
        local tooltip = getRollTooltip(rollData)
        cacheInitialRollTooltip("spec_roll:" .. i, rollData, tooltip)
        createRegisteredButton("spec_roll:" .. i, {
            click_function = funcName,
            function_owner = self,
            label = "d100",
            position = slot.roll_pos,
            scale = buttonScale,
            width = 420,
            height = 300,
            font_size = 170,
            color = getSpecAdvFieldColor(i) or buttonColor,
            font_color = buttonFontColor,
            tooltip = tooltip,
        })
    end
end

-- Безопасный обработчик ошибок для xpcall. debug.traceback в среде TTS/MoonSharp
-- сам по себе не всегда надёжен и в редких случаях может упасть при попытке
-- собрать трассировку — тогда исходная ошибка прорывается НАРУЖУ мимо xpcall,
-- то есть ровно та ситуация, для защиты от которой xpcall и добавлялся.
-- Оборачиваем сбор трассировки в pcall и в худшем случае просто возвращаем
-- текст ошибки как есть.
local function safeTraceback(errObj)
    local ok, trace = pcall(debug.traceback, tostring(errObj), 2)
    if ok and trace ~= nil then return trace end
    return tostring(errObj)
end

-- ПУБЛИЧНЫЙ API ДЛЯ ВТОРОГО (БОЕВОГО) ЛИСТА:
-- эти функции читают актуальные характеристики первого листа и ничего не меняют.
-- Второй объект TTS запрашивает их через object.call("getCharacteristicBonus", "str"),
-- object.call("getMaxWounds") и object.call("getCriticalWoundsLimit").
-- Бонус характеристики — десятки текущего значения.
function getCharacteristicBonus(key)
    local ch = IM_CHARACTERISTIC_BY_KEY[key]
    if ch == nil then return nil end
    local current = tonumber(getDisplayValueById(ch.current_id))
    if current == nil then return nil end
    return math.floor(current / 10)
end

-- Одноцелевой API для листа №2: возвращает актуальный бонус Силы без аргументов.
-- Object.call в Tabletop Simulator надёжно передаёт таблицу параметров, поэтому
-- отдельная функция без параметров исключает неоднозначность вызова со строкой.
function IM_API_strengthBonus()
    return getCharacteristicBonus("str")
end

-- Максимум обычных ран (Основная книга, стр. 88 и 214):
-- бонус Силы + удвоенный бонус Выносливости + бонус Силы воли.
function getMaxWounds()
    local strengthBonus = getCharacteristicBonus("str")
    local enduranceBonus = getCharacteristicBonus("tgh")
    local willpowerBonus = getCharacteristicBonus("wil")
    if strengthBonus == nil or enduranceBonus == nil or willpowerBonus == nil then return nil end
    return strengthBonus + (2 * enduranceBonus) + willpowerBonus
end

-- Предел неисцелённых критических ран равен бонусу Выносливости.
function getCriticalWoundsLimit()
    return getCharacteristicBonus("tgh")
end

-- Явная синхронизация счётчика обычных ран с текущим максимумом.
-- Вызывается после пересчёта характеристик и при загрузке, но НЕ из публичного getter-снимка.
local function syncWoundsCounter(notify)
    if sheetState == nil or type(sheetState.sharedCounters) ~= "table" then return nil, false end
    local woundsMax = getMaxWounds()
    if woundsMax == nil then return nil, false end
    local counters = sheetState.sharedCounters
    -- Смена характеристик не должна наносить урон или исцелять сама по себе.
    -- В старых сохранениях есть только остаток, поэтому первый предел берём из характеристик.
    local previousMax = tonumber(counters.woundsLimit) or woundsMax
    local taken = math.max(0, previousMax - (tonumber(counters.wounds) or previousMax))
    counters.woundsLimit = woundsMax
    local clamped = math.max(0, woundsMax - taken)
    if clamped ~= counters.wounds then
        counters.wounds = clamped
        saveDirty = true
        if notify ~= false then updateSave() end
        return woundsMax, true
    end
    return woundsMax, false
end

-- Порог Порчи по текущей спецификации проекта: бонус Выносливости + бонус Силы воли.
function getCorruptionThreshold()
    local enduranceBonus = getCharacteristicBonus("tgh")
    local willpowerBonus = getCharacteristicBonus("wil")
    if enduranceBonus == nil or willpowerBonus == nil then return nil end
    return enduranceBonus + willpowerBonus
end

-- Записывает принятое ведущим решение при пересечении порога Порчи.
-- Лист не выбирает вид проверки и не применяет последствия автоматически.
function showCorruptionDecisionDialog(playerColor)
    if type(sheetState) ~= "table" or sheetState.corruptionDecisionPending ~= true then return false end
    local player = getPlayerObject(playerColor)
    if player == nil then
        sendThemedToColor("Откройте задачу Порчи через контекстное меню листа.", playerColor, {1, 0.65, 0.3})
        return false
    end
    local corruption = tonumber(sheetState.counters.corruption) or 0
    local threshold = getCorruptionThreshold()
    local title = "Порча " .. tostring(corruption) .. ", порог " .. tostring(threshold or "неизвестен") ..
        ". Запишите принятое решение ведущего / результат; вид проверки выбирает ведущий."
    local ok, err = pcall(function()
        player.showInputDialog(title, tostring(sheetState.corruptionDecisionNote or ""), function(value, callbackColor)
            if value == nil or not sheetState.corruptionDecisionPending or sheetState.corruptionTransform then return end
            local note = tostring(value):match("^%s*(.-)%s*$") or ""
            local recipient = callbackColor or playerColor
            if note == "" then
                sendThemedToColor("Задача Порчи оставлена незавершённой: введите принятое решение или результат.", recipient, {1, 0.65, 0.3})
                return
            end
            sheetState.corruptionDecisionNote = note:sub(1, 1200)
            sheetState.corruptionDecisionPending = false
            sheetState.corruptionDecisionResolved = true
            updateSave()
            createDiceSpawnContextMenu()
            printInfoToAll("[D6F0FF]решение ведущего по превышению порога Порчи записано. Последствия не применялись автоматически.[-]", {0.75, 0.9, 1})
        end)
    end)
    if not ok then
        sendThemedToColor("Не удалось открыть задачу Порчи: " .. tostring(err), playerColor, {1, 0.65, 0.3})
        return false
    end
    return true
end

-- При первом превышении создаётся сохраняемая задача ведущему. Она не выбирает
-- за ведущего тип проверки. После успеха новые очки выше порога снова открывают задачу.
-- Цифра счётчика Порчи: ниже порога — зелёная, на пороге — оранжевая, выше — красная.
function getCorruptionDigitColor()
    if type(sheetState) ~= "table" or type(sheetState.counters) ~= "table" then return buttonFontColor end
    local corruption = tonumber(sheetState.counters.corruption) or 0
    local okThreshold, threshold = pcall(getCorruptionThreshold)
    if not okThreshold or threshold == nil or corruption <= 0 then return buttonFontColor end
    if corruption > threshold then return {0.80, 0.10, 0.10} end
    if corruption == threshold then return {0.85, 0.45, 0.00} end
    return {0.10, 0.50, 0.15}
end

function refreshCorruptionDigitColor()
    if UI == nil or UI.buttons == nil or UI.buttons["resource_counter_value:corruption"] == nil then return end
    editButtonByKey("resource_counter_value:corruption", {font_color = getCorruptionDigitColor()})
end

function checkCorruptionThreshold()
    if type(sheetState) ~= "table" or type(sheetState.counters) ~= "table" then return end
    pcall(refreshCorruptionDigitColor)
    local corruption = tonumber(sheetState.counters.corruption) or 0
    local threshold = getCorruptionThreshold()
    if threshold == nil then return end

    local exceeded = corruption > threshold
    local changed = false
    if exceeded then
        if not sheetState.corruptionWarningActive then
            printInfoToAll(
                "[FF8844]ПРЕДУПРЕЖДЕНИЕ: Порча [b]" .. tostring(corruption) .. "[/b]" ..
                " превышает порог [b]" .. tostring(threshold) .. "[/b]. Требуется решение ведущего.[-]",
                {1,0.45,0.2}
            )
            sheetState.corruptionWarningActive = true
            changed = true
        end
        -- Старые сохранения выше порога тоже получают задачу при первом запуске этой версии.
        if sheetState.corruptionDecisionResolved ~= true and sheetState.corruptionDecisionPending ~= true then
            sheetState.corruptionDecisionPending = true
            changed = true
            printInfoToAll("[FFAA55]Откройте контекстное меню листа: «Порча · источники и преображение…».[-]", {1,0.65,0.3})
        end
    else
        if sheetState.corruptionWarningActive or sheetState.corruptionDecisionPending or sheetState.corruptionDecisionResolved then
            sheetState.corruptionWarningActive = false
            sheetState.corruptionDecisionPending = false
            sheetState.corruptionDecisionResolved = false
            sheetState.corruptionDecisionNote = ""
            changed = true
        end
    end
    if changed then
        updateSave()
        if type(createDiceSpawnContextMenu) == "function" then createDiceSpawnContextMenu() end
    end
end



-- Производное значение меняется только в памяти. Список changed содержит те id,
-- чьи подписи действительно отличаются; только для них будет вызван editButton.
local function putDerivedValue(id, value, changed)
    local old = displayValues[id]
    local oldLabel = tostring(old == nil and "" or old)
    local newLabel = tostring(value == nil and "" or value)
    displayValues[id] = value
    if oldLabel ~= newLabel then
        changed[#changed + 1] = id
        return true
    end
    return false
end

local function computeCorruptionThresholdDisplay(changed)
    local threshold = getCorruptionThreshold()
    putDerivedValue("corruption_threshold",
        threshold == nil and "Порог риска: " .. DERIVED_PLACEHOLDER
            or ("Порог риска: " .. tostring(threshold)),
        changed)
end

local function computeCharacteristicValue(ch, changed)
    local startValue = getNumericTextboxValue(ch.start_id)
    local advances = normalizeAdvances(getTextboxValueById(ch.advance_id))
    local value = startValue == nil and DERIVED_PLACEHOLDER
        or (startValue + advances * CHAR_ADVANCE_VALUE)
    return putDerivedValue(ch.current_id, value, changed)
end

local function computeSkillValues(skill, changed)
    local characteristic = tonumber(getDisplayValueById(skill.characteristic_id))
    local advancement = normalizeAdvances(getTextboxValueById("adv_" .. skill.key))
    if characteristic == nil then
        putDerivedValue("cur_" .. skill.key, DERIVED_PLACEHOLDER, changed)
        putDerivedValue("tot_" .. skill.key, DERIVED_PLACEHOLDER, changed)
    else
        putDerivedValue("cur_" .. skill.key, characteristic, changed)
        putDerivedValue("tot_" .. skill.key,
            characteristic + advancement * SKILL_ADVANCE_VALUE, changed)
    end
end

local function computeSpecializationValue(i, changed)
    local skill = findIMSkillByKey(getSpecSkillKey(i))
    local skillTotal = skill and tonumber(getDisplayValueById("tot_" .. skill.key)) or nil
    local advancement = normalizeAdvances(getTextboxValueById("spec_adv_" .. i))
    local value = skillTotal == nil and DERIVED_PLACEHOLDER
        or (skillTotal + advancement * SKILL_ADVANCE_VALUE)
    return putDerivedValue("spec_total_" .. i, value, changed)
end

-- Полный проход используется только при начальной загрузке/явном вызове без id.
local function computeDerivedValues()
    local changed = {}
    for _, ch in ipairs(IM_CHARACTERISTICS) do
        computeCharacteristicValue(ch, changed)
    end
    for _, skill in ipairs(IM_SKILL_TOTALS) do
        computeSkillValues(skill, changed)
    end
    for i = 1, SPECIALIZATION_COUNT do
        computeSpecializationValue(i, changed)
    end
    computeCorruptionThresholdDisplay(changed)
    IMCorruption.computeDisplays(changed)
    return changed
end

local function renderChangedDisplays(changed)
    local changedTargets = {}
    for _, id in ipairs(changed) do
        editButtonByKey("display:" .. id, {
            label = tostring(displayValues[id]),
            font_color = getCharacteristicTextColor(id) or buttonFontColor,
        })
        changedTargets[id] = true
    end
    return changedTargets
end

local function computeAffectedValues(sourceId)
    local changed = {}
    local affectedSkills = {}
    local affectsCorruptionThreshold = false
    local affectsWoundLimit = false
    local characteristic = findCharacteristicByFieldId(sourceId)

    if characteristic ~= nil then
        computeCharacteristicValue(characteristic, changed)
        affectsCorruptionThreshold = characteristic.key == "tgh" or characteristic.key == "wil"
        affectsWoundLimit = characteristic.key == "str" or characteristic.key == "tgh" or characteristic.key == "wil"

        -- Изменение характеристики пересчитывает только связанные с ней навыки
        -- и специализации, выбравшие эти навыки.
        local skills = IM_SKILLS_BY_CHARACTERISTIC[characteristic.current_id] or {}
        for _, skill in ipairs(skills) do
            computeSkillValues(skill, changed)
            affectedSkills[skill.key] = true
        end
    else
        local skillKey = tostring(sourceId or ""):match("^adv_(.+)$")
        local skill = skillKey and IM_SKILL_BY_KEY[skillKey] or nil
        if skill ~= nil then
            computeSkillValues(skill, changed)
            affectedSkills[skill.key] = true
        else
            local specIndex = tonumber(tostring(sourceId or ""):match("^spec_adv_(%d+)$"))
                or tonumber(tostring(sourceId or ""):match("^spec_skill_(%d+)$"))
            if specIndex ~= nil and specIndex >= 1 and specIndex <= SPECIALIZATION_COUNT then
                computeSpecializationValue(specIndex, changed)
            end
        end
    end

    if next(affectedSkills) ~= nil then
        for i = 1, SPECIALIZATION_COUNT do
            local selectedSkill = getSpecSkillKey(i)
            if selectedSkill ~= nil and affectedSkills[selectedSkill] then
                computeSpecializationValue(i, changed)
            end
        end
    end

    if affectsCorruptionThreshold then computeCorruptionThresholdDisplay(changed) end
    if affectsCorruptionThreshold or IMCorruption.isField(sourceId) then IMCorruption.computeDisplays(changed) end
    return changed, affectsCorruptionThreshold, affectsWoundLimit
end

function updateAllCalculations(changedInputId)
    if updatingSkillTotals == true then return end
    updatingSkillTotals = true

    local ok, changed, affectsCorruptionThreshold, affectsWoundLimit = xpcall(function()
        if changedInputId == nil then
            return computeDerivedValues(), true, true
        end
        local affected, thresholdChanged, woundLimitChanged = computeAffectedValues(changedInputId)
        return affected, thresholdChanged, woundLimitChanged
    end, safeTraceback)

    updatingSkillTotals = false

    if not ok then
        reportSheet1Error("updateAllCalculations", changed)
        return
    end

    local changedTargets = renderChangedDisplays(changed)
    if changedInputId == nil or affectsCorruptionThreshold then
        checkCorruptionThreshold()
    end
    if affectsWoundLimit then
        syncWoundsCounter(true)
    end
    if next(changedTargets) ~= nil then
        pcall(updateRollTooltips, changedTargets)
    end
end

--=====================================================================
-- ДВИЖОК ПРОВЕРОК (Основная книга, стр. 185–189 и 213)
--=====================================================================

DIFFICULTIES = {
    {value = -30, name = "Очень сложная"},
    {value = -20, name = "Сложная"},
    {value = -10, name = "Трудная"},
    {value =   0, name = "Средняя"},
    {value =  20, name = "Рутинная"},
    {value =  40, name = "Лёгкая"},
    {value =  60, name = "Очень лёгкая"},
}

local function getDifficultyName(value)
    for _, d in ipairs(DIFFICULTIES) do
        if d.value == value then return d.name end
    end
    return nil
end

local function formatSigned(n)
    n = tonumber(n) or 0
    return (n >= 0 and "+" or "-") .. tostring(math.floor(math.abs(n)))
end

-- «Рутинная (+20)» или «модификатор +15».
local function describeModifier(value, boldValue)
    local name = getDifficultyName(value)
    local formatted = formatSigned(value)
    if boldValue then formatted = "[b]" .. formatted .. "[/b]" end
    if name ~= nil then return name .. " (" .. formatted .. ")" end
    return "модификатор " .. formatted
end

-- net > 0: преимущества, net < 0: помехи (взаимно сокращаются, стр. 189).
local function describeAdvantage(net, standalone)
    net = math.floor(tonumber(net) or 0)
    if net == 0 then return "нет" end
    local count = tostring(math.abs(net))
    if net > 0 then
        return (standalone == true and "Преимущество" or "преимущество")
            .. (net > 1 and (" ×" .. count) or "")
    end
    return (standalone == true and "Помеха" or "помеха")
        .. (net < -1 and (" ×" .. count) or "")
end

-- Первое преимущество/помеха меняет разряды, каждое следующее даёт ±10 к цели.
local function getAdvantageBonus(net)
    net = math.floor(tonumber(net) or 0)
    if net >= 2 then return 10 * (net - 1) end
    if net <= -2 then return -10 * (-net - 1) end
    return 0
end

-- Итоговая цель. Снизу ограничена нулём; сверху НЕ ограничена: десятки цели
-- выше 100 по-прежнему увеличивают КУ.
local function computeEffectiveTarget(baseTarget, modifier, net)
    local extra = getAdvantageBonus(net)
    local target = (tonumber(baseTarget) or 0) + (tonumber(modifier) or 0) + extra
    if target < 0 then target = 0 end
    return target, extra
end

-- Десятки и единицы кубиков -> значение 1..100 (00 = 100).
local function composeRollValue(tens, units)
    local value = (tonumber(tens) or 0) * 10 + (tonumber(units) or 0)
    if value == 0 then value = 100 end
    return value
end

-- success, sl, auto  (auto = "success" / "failure", если решило правило 01–05 / 96–00)
local function evaluateRoll(value, target)
    local sl = math.floor(target / 10) - math.floor(value / 10)
    local success = value <= target
    local auto = nil

    if value <= 5 then
        if not success then auto = "success" end
        success = true
    elseif value >= 96 then
        if success then auto = "failure" end
        success = false
    end

    -- Успех — не меньше +0, провал — не лучше −0.
    if success then
        if sl < 0 then sl = 0 end
    else
        if sl > 0 then sl = 0 end
    end
    return success, sl, auto
end

-- Оценка результата для выбора разрядов при преимуществе/помехе: любой успех лучше любого
-- провала, внутри группы — по КУ (±0,5 отделяет «+0» от «−0»).
local function scoreRoll(success, sl)
    return success and (sl + 0.5) or (sl - 0.5)
end

local function formatSL(success, sl)
    if sl > 0 then return "+" .. tostring(math.floor(sl)) end
    if sl < 0 then return "-" .. tostring(math.floor(-sl)) end
    return success and "+0" or "-0"
end

-- Исход по таблице стр. 187.
local function getOutcomeLabel(success, sl)
    if sl >= 5 then return "Поразительный успех" end
    if sl >= 3 then return "Впечатляющий успех" end
    if sl >= 1 then return "Успех" end
    if sl == 0 then return success and "Частичный успех" or "Частичный провал" end
    if sl >= -2 then return "Провал" end
    if sl >= -4 then return "Впечатляющий провал" end
    return "Поразительный провал"
end

-- p: baseTarget, modifier, advantage (чистое число), tens, units (0–9), combat (Бой/Стрельба);
--    необязательно от состояний листа №2: requiredRollMax (бросок выше — провал) и maxSL (потолок КУ успеха).
-- Нормализация счётчиков Судьбы для публичного API.
local function normalizeFateCounters(current, total)
    total = math.max(0, math.floor(tonumber(total) or 0))
    current = math.max(0, math.floor(tonumber(current) or 0))
    return math.min(current, total), total
end

local function changeFateCounters(current, total, id, operation, value)
    current, total = normalizeFateCounters(current, total)
    local n = tonumber(value)
    if n == nil or n ~= n or n == math.huge or n == -math.huge or n ~= math.floor(n) then
        return nil, nil, operation == "adjust" and "invalid_delta" or "invalid_value"
    end
    if operation == "adjust" then
        if id == "fate_current" then
            if n < 0 and current <= 0 then return nil, nil, "no_fate" end
            current = math.max(0, math.min(total, current + n))
        elseif id == "fate_total" then
            total = math.max(0, total + n)
            current = math.min(current, total)
        else
            return nil, nil, "unknown_counter"
        end
    elseif operation == "set" then
        if n < 0 then return nil, nil, "invalid_value" end
        if id == "fate_current" then
            current = math.min(total, n)
        elseif id == "fate_total" then
            total = n
            current = math.min(current, total)
        else
            return nil, nil, "unknown_counter"
        end
    else
        return nil, nil, "invalid_operation"
    end
    return current, total, nil
end

local function resolveTest(p)
    local talentAdvantage = p.talentPacket and p.talentPacket.aggregates and tonumber(p.talentPacket.aggregates.advantage) or 0
    local net = math.floor(tonumber(p.advantage) or 0) + talentAdvantage
    local target, extra = computeEffectiveTarget(p.baseTarget, p.modifier, net)
    local tens = math.floor(tonumber(p.tens) or 0)
    local units = math.floor(tonumber(p.units) or 0)

    local original = composeRollValue(tens, units)
    local value, finalTens, finalUnits, swapped = original, tens, units, false

    -- Преимущество/помеха: разряды меняются местами, если это выгодно/невыгодно (стр. 189).
    if net ~= 0 and tens ~= units then
        local alt = composeRollValue(units, tens)
        local scoreOriginal = scoreRoll(evaluateRoll(original, target))
        local scoreAlt = scoreRoll(evaluateRoll(alt, target))
        if (net > 0 and scoreAlt > scoreOriginal) or (net < 0 and scoreAlt < scoreOriginal) then
            value, finalTens, finalUnits, swapped = alt, units, tens, true
        end
    end

    local success, sl, auto = evaluateRoll(value, target)
    -- Дополнительные ограничения активных состояний (слепота/глухота, малое отравление).
    local rollMax = tonumber(p.requiredRollMax)
    if rollMax ~= nil and value > rollMax then
        success, sl, auto = false, math.min(0, sl), "condition_limit"
    end

    -- Сохраняем исходную оценку до adjustSL: триумф/фиаско зависят от сырого броска.
    local successRaw, slRaw = success, sl
    local adjustSL = math.max(0, math.floor(tonumber(p.adjustSL) or 0))
    if adjustSL > 0 then
        local adjustedSL = sl + adjustSL
        -- Автопровал 96–00 и ограничения активных состояний нельзя превратить в успех.
        -- Корректировка может поднять их только до −0, но не выше.
        if value >= 96 or auto == "condition_limit" then
            success = false
            sl = math.min(0, adjustedSL)
        else
            if not success and adjustedSL >= 0 then success = true end
            sl = success and math.max(0, adjustedSL) or math.min(0, adjustedSL)
        end
    end

    -- Талантная поправка КУ — отдельная стадия после состояний и до bonusSL экипировки.
    -- Натуральный автопровал/автоуспех и жёсткий предел состояния сохраняют приоритет.
    local talentPacket = type(p.talentPacket) == "table" and p.talentPacket or nil
    local talentAggregate = talentPacket ~= nil and type(talentPacket.aggregates) == "table"
        and talentPacket.aggregates.sl_adjustment or nil
    local requestedTalentSL = type(talentAggregate) == "number" and talentAggregate == math.floor(talentAggregate)
        and talentAggregate == talentAggregate and talentAggregate ~= math.huge and talentAggregate ~= -math.huge
        and talentAggregate or 0
    local talentSuccessBefore, talentSLBefore = success, sl
    if requestedTalentSL ~= 0 then
        local adjustedSL = sl + requestedTalentSL
        if value >= 96 or auto == "failure" or auto == "condition_limit" then
            success = false
            sl = math.min(0, adjustedSL)
        elseif auto == "success" then
            success = true
            sl = math.max(0, adjustedSL)
        else
            success = adjustedSL >= 0
            sl = success and math.max(0, adjustedSL) or math.min(0, adjustedSL)
        end
    end

    -- [IMGEAR] бонус успехов снаряжения (conditionMods.bonusSL): только при успехе, КУ не ниже +0.
    local bonusSLApplied, slBeforeBonus = 0, sl
    local gearBonus = math.floor(tonumber(p.bonusSL) or 0)
    do
        local bonus = gearBonus
        if bonus ~= 0 and success then
            local before = sl
            sl = sl + bonus
            if success and sl < 0 then sl = 0 end
            bonusSLApplied = sl - before -- итог после maxSL пересчитывается в результате
        end
    end
    if p.maxSL ~= nil and success then sl = math.min(sl, tonumber(p.maxSL) or sl) end

    -- Определяем, изменил ли талант конечный исход после тех же бонуса экипировки и maxSL.
    -- Если вклад полностью погашен ограничением, он не попадает в Broadcast.
    local baselineSuccess, baselineSL = talentSuccessBefore, talentSLBefore
    if gearBonus ~= 0 and baselineSuccess then
        baselineSL = baselineSL + gearBonus
        if baselineSL < 0 then baselineSL = 0 end
    end
    if p.maxSL ~= nil and baselineSuccess then baselineSL = math.min(baselineSL, tonumber(p.maxSL) or baselineSL) end
    local talentChangedResult = requestedTalentSL ~= 0
        and (success ~= baselineSuccess or sl ~= baselineSL)
    local talentSLReported = talentChangedResult and requestedTalentSL or 0
    local talentEffects = (talentChangedResult or talentAdvantage ~= 0) and talentPacket ~= nil
        and type(talentPacket.effects) == "table" and talentPacket.effects or {}
    local isDouble = (finalTens == finalUnits)
    local combat = (p.combat == true)

    return {
        baseTarget = tonumber(p.baseTarget) or 0,
        modifier = tonumber(p.modifier) or 0,
        advantage = net,
        advantageBonus = extra,
        target = target,
        original = original,
        value = value,
        swapped = swapped,
        tens = finalTens,
        units = finalUnits,
        success = success,
        sl = sl,
        slText = formatSL(success, sl),
        bonusSL = (bonusSLApplied ~= 0) and (sl - slBeforeBonus) or 0,
        adjustSL = adjustSL,
        talentSLAdjustment = talentSLReported,
        talentEffects = talentEffects,
        successRaw = successRaw,
        slRaw = slRaw,
        outcome = getOutcomeLabel(success, sl),
        auto = auto,
        isDouble = isDouble,
        combat = combat,
        triumph = combat and isDouble and successRaw,
        -- 99 и 00 — всегда фиаско (стр. 188); в Бою/Стрельбе дубль с исходным провалом (стр. 213).
        fiasco = (value >= 99) or (combat and isDouble and not successRaw),
        conditionLimit = (auto == "condition_limit"),
    }
end





--=====================================================================
-- СЛОЖНОСТЬ, ПРЕИМУЩЕСТВО И ПОМЕХА (кнопки)
--=====================================================================

function setRollModifier(value)
    if type(IMTalent) == "table" and type(IMTalent.isApplicationPending) == "function"
        and IMTalent.isApplicationPending() then
        sendThemedToAll("Дождитесь выбора эффектов талантов перед изменением сложности.", {1,0.8,0.3})
        return false
    end
    local nextValue = tonumber(value) or 0
    if (tonumber(sheetState.rollModifier) or 0) == nextValue then return false end
    sheetState.rollModifier = nextValue
    updateSave()
    updateModifierButtonVisuals()
    updateRollTooltips()
    return true
end

-- Системный ввод точной сложности (кнопка-дисплей модификатора; из контекстного меню пункты убраны в v48):
-- целое число, диапазон от -100 до +100.
function showRollModifierInputDialog(playerColor)
    local player = getPlayerObject(playerColor)
    if player == nil then return end

    player.showInputDialog(
        "Введите целый модификатор к цели (от −100 до +100). Уровни сложности: −30 / −20 / −10 / 0 / +20 / +40 / +60.",
        tostring(sheetState.rollModifier or 0),
        function(textValue, callbackColor)
            local value = tonumber(textValue)
            local recipient = callbackColor or playerColor

            if value == nil or value ~= math.floor(value) then
                sendThemedToColor("Модификатор должен быть целым числом.", recipient, {1,0.4,0.3})
                return
            end

            value = math.max(-100, math.min(100, value))
            setRollModifier(value)
            printInfoToColor(
                "Модификатор установлен: " .. describeModifier(value, true) .. ".",
                recipient,
                {0.8,0.95,1}
            )
        end
    )
end

-- ЛКМ показывает значение в личном чате; ПКМ открывает штатный диалог ввода.
function click_modifierDisplay(playerColor, altClick)
    local active = tonumber(sheetState.rollModifier) or 0
    if altClick then
        showRollModifierInputDialog(playerColor)
        return
    end

    sendThemedToColor(
        "Текущая сложность проверки: " .. describeModifier(active, true) .. ". ПКМ — изменить.",
        playerColor,
        {0.9,0.9,0.9}
    )
end

function click_modifier(i, player_color)
    local data = SHEET_LAYOUT.modifier[i]
    if data == nil then return end

    local value = tonumber(data.value) or 0
    setRollModifier(value)

    -- Настройка сложности касается только нажавшего игрока: в общий чат не пишем
    -- (текст совпадает с подтверждением из диалога «произвольный модификатор»).
    printInfoToColor("Модификатор установлен: " .. describeModifier(value, true) .. ".", player_color, {0.8,0.95,1})
end

function updateModifierButtonVisuals()
    local active = tonumber(sheetState.rollModifier) or 0
    local previous = lastModifierVisualValue

    -- При неизменном значении интерфейс уже актуален.
    if previous == active then return end
    lastModifierVisualValue = active

    -- Дисплей текущего значения меняет подпись при каждом изменении модификатора.
    editButtonByKey("modifier:current", {
        label = "Сложность: " .. formatSigned(active),
        color = active == 0 and buttonColor or {0.75, 0.85, 1},
        font_color = buttonFontColor,
        tooltip = "Текущая сложность: " .. describeModifier(active) .. ". ЛКМ — показать; ПКМ — задать значение от −100 до +100.",
    })

    -- У preset-кнопок меняется только подсветка прежнего и нового значения.
    -- При первой отрисовке кнопки уже созданы с базовым цветом, поэтому достаточно
    -- выделить активную; произвольный модификатор может не совпадать ни с одним preset.
    for i, data in ipairs(SHEET_LAYOUT.modifier) do
        local value = tonumber(data.value) or 0
        if value == active or (previous ~= nil and value == previous) then
            local label = (value >= 0 and "+" or "") .. tostring(value)
            editButtonByKey("modifier:" .. i, {
                label = label,
                color = value == active and {0.75, 0.85, 1} or buttonColor,
                font_color = buttonFontColor,
            })
        end
    end
end

function createModifierControls()
    for i, data in ipairs(SHEET_LAYOUT.modifier) do
        local funcName = "modifier" .. i
        self.setVar(funcName, function(_, player_color) click_modifier(i, player_color) end)

        createRegisteredButton("modifier:" .. i, {
            click_function = funcName,
            function_owner = self,
            label = (data.value >= 0 and "+" or "") .. tostring(data.value),
            position = data.pos,
            scale = buttonScale,
            width = data.width or 300,
            height = 300,
            font_size = data.font_size or 180,
            color = buttonColor,
            font_color = buttonFontColor,
            tooltip = "Сложность проверки: " .. describeModifier(data.value),
        })
    end

    local displayData = SHEET_LAYOUT.modifierDisplay
    local displayFuncName = "modifierDisplay"
    self.setVar(displayFuncName, function(_, playerColor, altClick)
        click_modifierDisplay(playerColor, altClick)
    end)

    local active = tonumber(sheetState.rollModifier) or 0
    createRegisteredButton("modifier:current", {
        click_function = displayFuncName,
        function_owner = self,
        label = "Сложность: " .. formatSigned(active),
        position = displayData.pos,
        scale = buttonScale,
        width = displayData.width or 1000,
        height = 300,
        font_size = displayData.font_size or 150,
        color = active == 0 and buttonColor or {0.75, 0.85, 1},
        font_color = buttonFontColor,
        tooltip = "Текущая сложность: " .. describeModifier(active) .. ". ЛКМ — показать; ПКМ — задать значение от −100 до +100.",
    })
end

function clearRollModifiers()
    if type(IMTalent) == "table" and type(IMTalent.isApplicationPending) == "function"
        and IMTalent.isApplicationPending() then
        sendThemedToAll("Дождитесь завершения выбора эффектов талантов перед сбросом модификаторов.", {1,0.8,0.3})
        return false
    end
    if (tonumber(sheetState.rollModifier) or 0) == 0 and (tonumber(sheetState.rollAdvantage) or 0) == 0 then return false end
    sheetState.rollModifier = 0
    sheetState.rollAdvantage = 0
    updateSave()
    updateModifierButtonVisuals()
    updateRollOptionVisuals()
    updateRollTooltips()
    return true
end

function updateRollOptionVisuals()
    local sticky = sheetState.rollSticky == true
    local signature = tostring(sticky)
    if lastRollOptionVisualState == signature then return end
    lastRollOptionVisualState = signature

    local data = SHEET_LAYOUT.rollOptions[1]
    if data == nil then return end

    editButtonByKey("option:" .. data.id, {
        label = sticky and "Постоянно" or "Одноразово",
        color = sticky and {0.75, 0.85, 1} or buttonColor,
        font_color = buttonFontColor,
        tooltip = sticky
            and "Сложность и выбранное преимущество/помеха сохраняются после проверки."
            or "Выбранное преимущество/помеха и сложность сбрасываются после каждой проверки.",
    })
end

-- Переключает режим «одноразово/постоянно». Общая точка для кнопки на листе и пункта меню:
-- раньше они делали разное (меню не обновляло подсказки бросков) и писали в разные каналы.
-- Подтверждение получает только нажавший игрок.
function toggleRollSticky(playerColor)
    if type(IMTalent) == "table" and type(IMTalent.isApplicationPending) == "function"
        and IMTalent.isApplicationPending() then
        sendThemedToColor("Дождитесь завершения выбора эффектов талантов перед сменой режима модификаторов.", playerColor, {1,0.8,0.3})
        return false
    end
    sheetState.rollSticky = not (sheetState.rollSticky == true)
    updateSave()
    updateRollOptionVisuals()
    createDiceSpawnContextMenu()

    printInfoToColor(
        sheetState.rollSticky and "Модификаторы теперь постоянные." or "Модификаторы теперь одноразовые.",
        playerColor, {0.85,0.95,1}
    )
    return true
end

function click_rollOption(i, player_color)
    local data = SHEET_LAYOUT.rollOptions[i]
    if data == nil or data.id ~= "sticky" then return end
    toggleRollSticky(player_color)
end

function createRollOptionControls()
    for i, data in ipairs(SHEET_LAYOUT.rollOptions) do
        local funcName = "rollOption" .. i
        self.setVar(funcName, function(_, player_color) click_rollOption(i, player_color) end)
        createRegisteredButton("option:" .. data.id, {
            click_function = funcName,
            function_owner = self,
            label = data.button_label or "",
            position = data.pos,
            scale = buttonScale,
            width = data.width or 800,
            height = 300,
            font_size = data.font_size or 170,
            color = buttonColor,
            font_color = buttonFontColor,
            tooltip = "",
        })
    end
end

function createFateControls()
    for i, data in ipairs(SHEET_LAYOUT.fateControls) do
        local funcName = "fateControl" .. i
        self.setVar(funcName, function(_, player_color) click_fateControl(i, player_color) end)

        createRegisteredButton("fate:" .. data.action, {
            click_function = funcName,
            function_owner = self,
            label          = data.button_label or "",
            position       = data.pos,
            scale          = buttonScale,
            width          = data.width or 1000,
            height         = 300,
            font_size      = data.font_size or 160,
            color          = buttonColor,
            font_color     = buttonFontColor,
            tooltip        = data.tooltip or "",
        })
    end
end

function click_fateControl(i, player_color)
    local data = SHEET_LAYOUT.fateControls[i]
    if data == nil then return end

    if data.action == "spend" then
        spendFatePoint(player_color)
    elseif data.action == "restore_session" then
        restoreFateSession(player_color)
    end
end

function getFateValues()
    return normalizeFateCounters(getTextboxValueById("fate_current"), getTextboxValueById("fate_total"))
end

function printFateBalance(playerColor)
    local current, total = getFateValues()
    local message = string.format("Судьба: текущие [b]%d[/b] / всего [b]%d[/b].", current, total)
    if getPlayerObject(playerColor) ~= nil then
        printInfoToColor(message, playerColor, {0.75,0.9,1})
    else
        printInfoToAll(message, {0.75,0.9,1})
    end
end

-- Обычная трата: очко остаётся в общем запасе и возвращается в начале задания.
function spendFatePoint(player_color)
    local current, total = getFateValues()
    if current <= 0 then
        sendThemedToAll(formatRollHeader(player_color) .. " — [FF6B6B]очков Судьбы не осталось[-]", getMessageColor())
        return
    end

    setTextboxValueById("fate_current", current - 1)
    updateSave()
    printInfoToAll(
        formatRollHeader(player_color) .. " тратит очко Судьбы. Доступно: [FFDD55][b]" ..
        tostring(current - 1) .. "[/b][-], общий запас: [b]" .. tostring(total) .. "[/b].",
        getMessageColor()
    )
end

-- Новое задание: запускает общее подтверждение пары; лист 2 координирует сброс ресурсов и восстановление Судьбы.
function restoreFateSession(player_color)
    -- Кнопка на листе 1 остаётся доступной, но запускает общий мастер пары:
    -- предметы/эффекты листа 2 и текущая Судьба сбрасываются одним подтверждением.
    local guid = type(sheetState) == "table" and tostring(sheetState.linkedSheet2Guid or "") or ""
    if guid == "" then
        sendThemedToColor("Для общей команды «Новая встреча / задание» сначала подключите лист №2.", player_color, {1, 0.65, 0.35})
        return false
    end
    local ok, obj = pcall(function() return getObjectFromGUID(guid) end)
    if not ok or obj == nil then
        sendThemedToColor("Связанный лист №2 недоступен. Судьба не изменена.", player_color, {1, 0.65, 0.35})
        return false
    end
    local apiOk, api = pcall(function() return obj.getVar("IM_S2_API") end)
    if not apiOk or tonumber(api) == nil or tonumber(api) < 4 then
        sendThemedToColor("Связанный лист №2 не поддерживает общую команду новой встречи. Судьба не изменена.", player_color, {1, 0.65, 0.35})
        return false
    end
    local callOk, response = pcall(function()
        return obj.call("IM_S2_beginNewSession", {guid = self.getGUID(), color = player_color})
    end)
    if not callOk or type(response) ~= "table" or response.ok ~= true then
        sendThemedToColor("Не удалось открыть общую команду новой встречи. Судьба не изменена.", player_color, {1, 0.65, 0.35})
        return false
    end
    return true
end



--=====================================================================
-- ФИЗИЧЕСКИЕ КУБИКИ TTS
--=====================================================================

local diceTypeToObjectName = {
    [4]  = "Die_4",
    [6]  = "Die_6",
    [8]  = "Die_8",
    [10] = "Die_10",
    [12] = "Die_12",
    [20] = "Die_20",
}

local DICE_CLEANUP_DELAY_SECONDS = 5        -- по умолчанию: сколько секунд кубики лежат на столе после результата
                                        -- (игрок может задать своё значение или отключить удаление: sheetState.diceLifetime)
local DICE_KEPT_SLOT_RELEASE_SECONDS = 60    -- при «не удалять»: через сколько секунд слот броска освобождается
local DICE_SETTLE_TIMEOUT_SECONDS = 10      -- предельное ожидание остановки; после него результат берётся как есть
local DICE_DROP_HEIGHT = 3                  -- высота над столом, с которой появляются кубики
local DICE_TOSS_FORCE = 8                   -- вертикальный импульс подброса
local DICE_SPAWN_FREEZE_FRAMES = 5          -- кадров от создания кубика до первого подброса
local DICE_SECOND_TOSS_DELAY_FRAMES = 15    -- пауза до второго подброса (траектория менее повторяема)
local DICE_SPIN_STRENGTH = 600              -- разброс начального вращения по каждой оси
local DICE_SPAWN_LOCAL_POS = {0, -1.7}      -- точка броска по умолчанию в координатах листа {x, z}
local DICE_THROW_FORWARD_STEP = -0.4        -- сдвиг по z для каждого следующего одновременного броска
local diceThrowSlotOccupied = {}            -- занятые слоты одновременных бросков (чтобы кубики не сливались)

local function randomDiceSpin()
    return {
        (math.random() - 0.5) * 2 * DICE_SPIN_STRENGTH,
        (math.random() - 0.5) * 2 * DICE_SPIN_STRENGTH,
        (math.random() - 0.5) * 2 * DICE_SPIN_STRENGTH,
    }
end

-- Время жизни кубиков после результата, сек: своё значение игрока или значение по умолчанию.
-- Отрицательный результат означает «кубики не удаляются».
function getDiceLifetime()
    local custom = tonumber(sheetState.diceLifetime)
    if custom ~= nil then return custom end
    return DICE_CLEANUP_DELAY_SECONDS
end

-- Сдвиг слота в МИРОВЫХ координатах {dx, dz}. DICE_THROW_FORWARD_STEP задан в локальных единицах
-- листа, а в мире они умножаются на масштаб листа, поэтому для пользовательской точки (она
-- уже мировая) шаг нужно переводить так же, как для точки по умолчанию. Иначе сдвиг оказывался
-- в масштаб раз меньше и кубики последовательных бросков падали друг на друга.
local function getDiceSlotWorldOffset(slot)
    local origin = self.positionToWorld({0, 0, 0})
    local shifted = self.positionToWorld({0, 0, -DICE_THROW_FORWARD_STEP * slot})
    return shifted[1] - origin[1], shifted[3] - origin[3]
end

-- Берём либо пользовательскую мировую точку, либо точку относительно листа.
local function getDiceReferencePosition(slotIndex)
    local slot = slotIndex or 0

    if sheetState.diceSpawnPoint ~= nil then
        local dx, dz = getDiceSlotWorldOffset(slot)
        return {
            sheetState.diceSpawnPoint[1] + dx,
            sheetState.diceSpawnPoint[2],
            sheetState.diceSpawnPoint[3] + dz,
        }
    end

    local worldPos = self.positionToWorld({
        DICE_SPAWN_LOCAL_POS[1],
        0,
        DICE_SPAWN_LOCAL_POS[2] - DICE_THROW_FORWARD_STEP * slot,
    })

    return {
        worldPos[1],
        self.getPosition()[2],
        worldPos[3],
    }
end

-- Создаём настоящую физическую кость TTS.
local function spawnPhysicalDie(objectName, position, hiddenFrom)
    local die = spawnObject({
        type = objectName,
        position = position,
        rotation = {
            math.random(0,360),
            math.random(0,360),
            math.random(0,360),
        },
        scale = {1,1,1},
    })

    if die == nil then return nil end

    -- На время броска запрещаем ручное перетаскивание и планируем оба подброса.
    -- Если настройка/планирование завершится ошибкой, удаляем уже созданный объект:
    -- иначе он останется на столе вне списка кубиков текущего броска.
    local setupOk, setupErr = pcall(function()
        die.interactable = false
        if hiddenFrom then die.setInvisibleTo(hiddenFrom) end

        Wait.frames(function()
            if not die.isDestroyed() then
                die.roll()
                die.addForce({0, DICE_TOSS_FORCE, 0}, 3)
                die.setAngularVelocity(randomDiceSpin())
            end
        end, DICE_SPAWN_FREEZE_FRAMES)

        -- Второй подброс делает траекторию менее повторяемой.
        Wait.frames(function()
            if not die.isDestroyed() then
                die.roll()
                die.addForce({0, DICE_TOSS_FORCE, 0}, 3)
                die.setAngularVelocity(randomDiceSpin())
            end
        end, DICE_SPAWN_FREEZE_FRAMES + DICE_SECOND_TOSS_DELAY_FRAMES)
    end)
    if not setupOk then
        pcall(function()
            if not die.isDestroyed() then die.destruct() end
        end)
        error(setupErr, 0)
    end

    return die
end

-- Четыре кубика в первом ряду сохраняют прежние координаты. Следующие ряды
-- размещаются по оси Z, чтобы большие наборы (например, 10d100 = 20 d10)
-- не уходили далеко за пределы стола по оси X.
local DICE_SPAWN_COLUMNS = 4
local DICE_SPAWN_ROW_SPACING = 1.4

local function getPhysicalDieSpawnPosition(referencePos, spawnIndex)
    local zeroIndex = spawnIndex - 1
    local column = zeroIndex % DICE_SPAWN_COLUMNS
    local row = math.floor(zeroIndex / DICE_SPAWN_COLUMNS)

    return {
        referencePos[1] + (column - (DICE_SPAWN_COLUMNS - 1) / 2) * 0.7 + (math.random() - 0.5) * 0.25,
        referencePos[2] + DICE_DROP_HEIGHT + spawnIndex * 0.15,
        referencePos[3] + row * DICE_SPAWN_ROW_SPACING + (math.random() - 0.5) * 1.2,
    }
end

-- Этап 1. Подготовка результатов и резервирование слота для физического броска.
local function createDiceRollState(groups, hiddenFrom)
    local state = {
        groups = groups,
        hiddenFrom = hiddenFrom,
        dice = {},
        results = {},
        percentilePairs = {},
        physicalDiceNeeded = 0,
        spawnIndex = 0,
        slotIndex = nil,
        referencePos = nil,
        finished = false,
        creationError = nil,
        waitError = nil,
    }

    for _, group in ipairs(groups) do
        state.results[group.name] = {values = {}, total = 0}
        state.percentilePairs[group.name] = {}

        if group.diceType == 100 then
            state.physicalDiceNeeded = state.physicalDiceNeeded + group.diceCount * 2
        elseif group.diceType == 5 then
            state.physicalDiceNeeded = state.physicalDiceNeeded + group.diceCount
        elseif diceTypeToObjectName[group.diceType] ~= nil then
            state.physicalDiceNeeded = state.physicalDiceNeeded + group.diceCount
        end
    end

    if state.physicalDiceNeeded > 0 then
        local slotIndex = 0
        while diceThrowSlotOccupied[slotIndex] ~= nil do
            slotIndex = slotIndex + 1
        end
        state.slotIndex = slotIndex
        -- Храним владельца слота, а не только boolean: отложенный callback
        -- старого броска не сможет освободить слот, уже занятый новым броском.
        diceThrowSlotOccupied[slotIndex] = state
    end

    state.referencePos = getDiceReferencePosition(state.slotIndex)
    return state
end

-- Этап 2а. Создание одной физической кости и регистрация её роли в группе.
local function addPhysicalDie(state, objectName, groupName, logicalIndex, role, transform)
    state.spawnIndex = state.spawnIndex + 1
    local die = spawnPhysicalDie(objectName, getPhysicalDieSpawnPosition(state.referencePos, state.spawnIndex),state.hiddenFrom)

    if die ~= nil then
        table.insert(state.dice, {
            obj = die,
            group = groupName,
            logicalIndex = logicalIndex,
            role = role,
            transform = transform,
        })
    end
end

-- Этап 2б. Создание всех физических костей и генерация тех групп, для которых
-- в TTS нет подходящего объекта кости (они остаются программными бросками).
local function createPhysicalDiceForGroups(state)
    for _, group in ipairs(state.groups) do
        for logicalIndex = 1, group.diceCount do
            if group.diceType == 100 then
                -- Каждый d100 — отдельная пара d10: десятки и единицы.
                for _, role in ipairs({"tens", "units"}) do
                    addPhysicalDie(state, "Die_10", group.name, logicalIndex, role, nil)
                end
            else
                local objectName = diceTypeToObjectName[group.diceType]
                local transform = nil

                if group.diceType == 5 then
                    -- В TTS нет штатного d5. Пары 1-2...9-10 дают 1...5.
                    objectName = "Die_10"
                    transform = function(value)
                        return math.ceil(value / 2)
                    end
                end

                if objectName == nil then
                    local value = math.random(1, group.diceType)
                    table.insert(state.results[group.name].values, value)
                    state.results[group.name].total = state.results[group.name].total + value
                else
                    addPhysicalDie(state, objectName, group.name, logicalIndex, nil, transform)
                end
            end
        end
    end
end

-- Этап 3. Сбор значений после остановки костей и формирование d100.
local function collectPhysicalDiceResults(state)
    for _, entry in ipairs(state.dice) do
        if entry.obj ~= nil and not entry.obj.isDestroyed() then
            local value = entry.obj.getValue()

            if entry.role ~= nil then
                state.percentilePairs[entry.group][entry.logicalIndex] =
                    state.percentilePairs[entry.group][entry.logicalIndex] or {}
                state.percentilePairs[entry.group][entry.logicalIndex][entry.role] = value
            else
                if entry.transform ~= nil then
                    value = entry.transform(value)
                end
                table.insert(state.results[entry.group].values, value)
                state.results[entry.group].total = state.results[entry.group].total + value
            end
        end
    end

    -- Не подменяем отсутствующую физическую кость случайным значением.
    if state.creationError ~= nil then
        state.results.error = "ошибка создания физических кубиков: " .. tostring(state.creationError)
    elseif #state.dice < state.physicalDiceNeeded then
        if #state.dice == 0 then
            state.results.error = "физические кубики не создались"
        else
            state.results.error = "не все физические кубики удалось создать"
        end
    end

    -- Если физический набор не создался целиком, не формируем фиктивные значения
    -- d100 из отсутствующих десятков/единиц. Уже рассчитанные программные группы
    -- остаются в results, но вызывающий обязан учитывать results.error.
    if state.physicalDiceNeeded > 0 and #state.dice == 0 then return end

    -- d100: 10 на d10 воспринимаем как 0. 00+0 = 100.
    for _, group in ipairs(state.groups) do
        if group.diceType == 100 then
            for logicalIndex = 1, group.diceCount do
                local pair = state.percentilePairs[group.name][logicalIndex] or {}
                local tens = (tonumber(pair.tens) or 0) % 10
                local units = (tonumber(pair.units) or 0) % 10

                local value = tens * 10 + units
                if value == 0 then value = 100 end

                state.results[group.name].digits = state.results[group.name].digits or {}
                state.results[group.name].digits[logicalIndex] = {
                    tens = tens,
                    units = units,
                }

                table.insert(state.results[group.name].values, value)
                state.results[group.name].total = state.results[group.name].total + value
            end
        end
    end
end

-- Этап 4а. Возвращаем физические кости в интерактивный режим после результата.
local function makePhysicalDiceInteractable(state)
    if state.hiddenFrom then return end
    for _, entry in ipairs(state.dice) do
        if entry.obj ~= nil and not entry.obj.isDestroyed() then
            entry.obj.interactable = true
        end
    end
end

-- Этап 4б. Освобождение слота идемпотентно и только владельцем этого слота.
local function releaseDiceThrowSlot(state)
    local slotIndex = state.slotIndex
    if slotIndex ~= nil and diceThrowSlotOccupied[slotIndex] == state then
        diceThrowSlotOccupied[slotIndex] = nil
    end
    state.slotIndex = nil
end

-- Этап 4в. Удаление физических костей и освобождение слота.
local function cleanupPhysicalDice(state)
    for _, entry in ipairs(state.dice) do
        if entry.obj ~= nil then
            local ok, err = pcall(function()
                if not entry.obj.isDestroyed() then
                    entry.obj.destruct()
                end
            end)
            if not ok then
                reportSheet1Error("rollPhysicalDiceGroups / очистка кубика", err)
            end
        end
    end
    releaseDiceThrowSlot(state)
end

-- Этап 4г. Планирование очистки или отложенного освобождения слота при
-- настройке «не удалять». Если физические кости не создавались, слот не удерживается.
local function schedulePhysicalDiceCleanup(state)
    if #state.dice == 0 then
        releaseDiceThrowSlot(state)
        return
    end

    local lifetime = getDiceLifetime()
    if state.hiddenFrom and lifetime<0 then lifetime=DICE_CLEANUP_DELAY_SECONDS end
    if lifetime < 0 then
        if state.slotIndex ~= nil then
            local ok, err = pcall(function()
                Wait.time(function()
                    releaseDiceThrowSlot(state)
                end, DICE_KEPT_SLOT_RELEASE_SECONDS)
            end)
            if not ok then
                reportSheet1Error("rollPhysicalDiceGroups / таймер освобождения слота", err)
                releaseDiceThrowSlot(state)
            end
        end
    else
        local ok, err = pcall(function()
            Wait.time(function()
                cleanupPhysicalDice(state)
            end, lifetime)
        end)
        if not ok then
            reportSheet1Error("rollPhysicalDiceGroups / таймер очистки кубиков", err)
            cleanupPhysicalDice(state)
        end
    end
end

-- Завершение едино для обычного результата, тайм-аута и ошибки ожидания.
local function completePhysicalDiceRoll(state, onComplete)
    if state.finished then return end
    state.finished = true

    local collectOk, collectErr = pcall(collectPhysicalDiceResults, state)
    if not collectOk then
        state.results.error = "не удалось собрать результат физических кубиков"
        reportSheet1Error("rollPhysicalDiceGroups / сбор результата", collectErr)
    end
    if state.waitError ~= nil and state.results.error == nil then
        state.results.error = "ошибка ожидания остановки кубиков: " .. tostring(state.waitError)
    end

    local interactableOk, interactableErr = pcall(makePhysicalDiceInteractable, state)
    if not interactableOk then
        reportSheet1Error("rollPhysicalDiceGroups / возврат интерактивности", interactableErr)
    end

    local callbackOk, callbackErr = pcall(onComplete, state.results)
    if not callbackOk then
        reportSheet1Error("rollPhysicalDiceGroups / обработчик результата", callbackErr)
    end

    schedulePhysicalDiceCleanup(state)
end

local function arePhysicalDiceResting(state)
    for _, entry in ipairs(state.dice) do
        if entry.obj ~= nil then
            local ok, destroyedOrResting = pcall(function()
                if entry.obj.isDestroyed() then return true end
                return entry.obj.resting
            end)
            if not ok then
                state.waitError = destroyedOrResting
                return true
            end
            if destroyedOrResting ~= true then
                return false
            end
        end
    end
    return true
end

-- Универсальный физический бросок.
-- groups = {{name = "d100", diceType = 100, diceCount = 1}, ...}; итог приходит в onComplete(results):
--   results[name] = {values = {...}, total = N, digits = {{tens=, units=}, ...}} (digits — только для d100);
--   results.error — текст, если кубики не создались или создались не все.
-- d100 = пара физических d10; d5 = d10 с делением пополам; остальные грани — физическая
-- кость из каталога или программный случайный бросок, если в TTS нет подходящего объекта.
function rollPhysicalDiceGroups(groups, onComplete, hiddenFrom)
    local state = createDiceRollState(groups,hiddenFrom)

    -- Ошибка одного spawnObject не оставляет занятый слот навсегда: уже созданные
    -- кости дожидаются остановки, после чего вызывающий получает ошибку результата.
    local createOk, createErr = pcall(createPhysicalDiceForGroups, state)
    if not createOk then
        state.creationError = createErr
        reportSheet1Error("rollPhysicalDiceGroups / создание кубиков", createErr)
    end

    local finish = function()
        completePhysicalDiceRoll(state, onComplete)
    end

    -- Если физических костей нет, это либо программный бросок неизвестного TTS-типа,
    -- либо полный отказ spawnObject. В обоих случаях результат можно вернуть сразу.
    if #state.dice == 0 then
        finish()
        return
    end

    local waitOk, waitErr = pcall(function()
        Wait.frames(function()
            local conditionOk, conditionErr = pcall(function()
                Wait.condition(
                    finish,
                    function() return arePhysicalDiceResting(state) end,
                    DICE_SETTLE_TIMEOUT_SECONDS,
                    finish
                )
            end)
            if not conditionOk then
                state.waitError = conditionErr
                finish()
            end
        end, DICE_SPAWN_FREEZE_FRAMES + DICE_SECOND_TOSS_DELAY_FRAMES + 10)
    end)
    if not waitOk then
        state.waitError = waitErr
        finish()
    end
end


--=====================================================================
-- НАСТРОЙКА ТОЧКИ БРОСКА КУБИКОВ
--=====================================================================

local pendingDiceSpawnPointColor = nil  -- игрок, который сейчас выбирает точку (nil — выбор не идёт)

function onClickSetDiceSpawnPoint(playerColor)
    pendingDiceSpawnPointColor = playerColor
    sendThemedToColor(
        "Наведите курсор на нужное место на столе и нажмите Tab.",
        playerColor,
        {1,1,1}
    )
end

function onClickResetDiceSpawnPoint(playerColor)
    sheetState.diceSpawnPoint = nil
    pendingDiceSpawnPointColor = nil
    updateSave()

    printInfoToColor(
        "Точка броска сброшена. Используется положение по умолчанию.",
        playerColor,
        {1,0.85,0.2}
    )

    createDiceSpawnContextMenu()
end

-- Число секунд без хвоста «.0»: 5 → "5", 2.5 → "2.5".
function formatSeconds(value)
    return string.format("%g", tonumber(value) or 0)
end

-- Текущее время жизни кубиков словами: для пункта меню и сообщений.
function describeDiceLifetime(boldValue)
    local lifetime, suffix
    if sheetState.diceLifetime == nil then
        lifetime, suffix = DICE_CLEANUP_DELAY_SECONDS, " с (по умолчанию)"
    else
        lifetime = getDiceLifetime()
        if lifetime < 0 then return "не удалять" end
        suffix = " с"
    end
    local valueText = formatSeconds(lifetime)
    if boldValue then valueText = "[b]" .. valueText .. "[/b]" end
    return valueText .. suffix
end

-- Диалог времени жизни кубиков:
--   пустое поле — значение по умолчанию; отрицательное число — не удалять кубики автоматически;
--   0 — убрать сразу после результата; иначе — столько секунд (до 3600).
function showDiceLifetimeDialog(playerColor)
    local player = getPlayerObject(playerColor)
    if player == nil then return end

    -- При значении по умолчанию поле пустое: пустой ввод как раз и означает «по умолчанию».
    local prefill = sheetState.diceLifetime == nil and "" or formatSeconds(getDiceLifetime())
    player.showInputDialog(
        "Сколько секунд кубики остаются на столе после результата? Пусто — по умолчанию (" ..
        formatSeconds(DICE_CLEANUP_DELAY_SECONDS) .. " с); отрицательное число — не удалять кубики; 0 — убрать сразу.",
        prefill,
        function(textValue, callbackColor)
            if textValue == nil then return end
            local recipient = callbackColor or playerColor
            local entered = tostring(textValue):match("^%s*(.-)%s*$") or ""
            entered = entered:gsub(",", ".")

            if entered == "" then
                sheetState.diceLifetime = nil
                printInfoToColor(
                    "Время жизни кубиков сброшено к значению по умолчанию: " .. describeDiceLifetime(true) .. ".",
                    recipient, {1,0.85,0.2}
                )
            else
                -- Сначала проверяем формат, и только потом переводим в число: tonumber() от текста может вернуть nil.
                local seconds = entered:match("^%-?%d+%.?%d*$") and tonumber(entered) or nil
                if seconds == nil then
                    sendThemedToColor("Введите число секунд (5 или 2.5), пусто — по умолчанию, отрицательное — не удалять.", recipient, {1,0.4,0.3})
                    return
                end
                if seconds > 3600 then
                    sendThemedToColor("Время жизни кубиков не может быть больше 3600 секунд.", recipient, {1,0.4,0.3})
                    return
                end
                sheetState.diceLifetime = seconds < 0 and -1 or seconds
                printInfoToColor("Время жизни кубиков: " .. describeDiceLifetime(true) .. ".", recipient, {0.3,1,0.3})
            end
            updateSave()
            createDiceSpawnContextMenu()
        end
    )
end

function onPlayerPing(player, position)
    if pendingDiceSpawnPointColor ~= nil and player.color == pendingDiceSpawnPointColor then
        sheetState.diceSpawnPoint = {position.x, position.y, position.z}
        pendingDiceSpawnPointColor = nil
        updateSave()

        printInfoToColor(
            "Точка появления физических кубиков установлена.",
            player.color,
            {0.3,1,0.3}
        )

        createDiceSpawnContextMenu()
    end
end


-- Поля ввода по группам блокировки; строится при первом обращении (до загрузки скрипта
-- findCharacteristicByFieldId ещё не определена, а группа поля зависит от неё).
local lockGroupFields = nil
local function getLockGroupFields(groupKey)
    if lockGroupFields == nil then
        lockGroupFields = {}
        for _, field in ipairs(SHEET_LAYOUT.textbox) do
            local key = getTextboxLockGroup(field.id)
            if key ~= nil then
                local list = lockGroupFields[key]
                if list == nil then
                    list = {}
                    lockGroupFields[key] = list
                end
                list[#list + 1] = field
            end
        end
    end
    return lockGroupFields[groupKey] or {}
end

-- ---------------------------------------------------------------------
-- IMLOCKSNAP_EMBED · восстановление блока после разблокировки
-- Снимков два вида. 1) Разблокировка блока (toggleInputLockGroup) вызывает lockSnap.take: sheetState.lockSnap[блок][поле]
-- хранит значения к началу правки (один снимок на блок, сохраняется). 2) onLoad вызывает lockSnap.takeAll: lockSnap.loaded[блок]
-- хранит значения на момент загрузки листа (только в памяти, при каждой загрузке заново), чтобы вернуть блок, не нажимая чекбокс.
-- ПКМ по листу → «Блоки: восстановить…» возвращает РАЗБЛОКИРОВАННЫЙ блок к выбранному снимку (заблокированные в меню
-- не показываются). Восстановление отменяется (значения «до» держатся в памяти до перезагрузки).
-- Счётчики и валюты не восстанавливаются: это не поля ввода.
-- ---------------------------------------------------------------------
local lockSnap = {undo = {}, loaded = {}}

-- Снимок полей блока: вызывать при разблокировке ДО syncLiveInputValuesToState().
function lockSnap.take(key)
    local snap, count = {}, 0
    for _, field in ipairs(getLockGroupFields(key)) do
        snap[field.id] = tostring(sheetState.values[field.id] or "")
        count = count + 1
    end
    if count == 0 then return end -- у блока нет полей ввода
    sheetState.lockSnap = sheetState.lockSnap or {}
    sheetState.lockSnap[key] = snap
    updateSave()
end

-- Снимок всех блоков на момент загрузки листа (в сохранение не попадает).
function lockSnap.takeAll()
    lockSnap.loaded, lockSnap.undo = {}, {}
    for _, group in ipairs(LOCK_GROUPS) do
        local fields = getLockGroupFields(group.key)
        if #fields > 0 then
            local snap = {}
            for _, field in ipairs(fields) do snap[field.id] = tostring(sheetState.values[field.id] or "") end
            lockSnap.loaded[group.key] = snap
        end
    end
end

function lockSnap.same(a, b)
    for id, value in pairs(a) do
        if b[id] ~= value then return false end
    end
    for id in pairs(b) do
        if a[id] == nil then return false end
    end
    return true
end

function lockSnap.diff(snap)
    local count = 0
    for id, value in pairs(snap) do
        if tostring(sheetState.values[id] or "") ~= value then count = count + 1 end
    end
    return count
end

-- Записывает значения из snap в изменившиеся поля и пересчитывает зависимое. Возвращает значения «до» и их число.
function lockSnap.apply(snap)
    local before, ids = {}, {}
    for id, value in pairs(snap) do
        local current = tostring(sheetState.values[id] or "")
        if current ~= value then
            before[id] = current
            ids[#ids + 1] = id
            sheetState.values[id] = value
            forceRestoreInputValue(id, value)
        end
    end
    for _, id in ipairs(ids) do
        if IMTalent.refreshForField ~= nil then IMTalent.refreshForField(id) end
        updateAllCalculations(id)
    end
    updateSave()
    return before, #ids
end

function lockSnap.run(key, snap, color, verb, keepUndo)
    -- Диалог мог быть открыт до блокировки: повторно проверяем её перед записью.
    if sheetState.locks ~= nil and sheetState.locks[key] == true then
        notifyPlayerOrAll("Блок «" .. LOCK_GROUP_BY_KEY[key].label .. "» заблокирован: восстановление не выполнено.", color, {1,0.8,0.3})
        return
    end
    local before, count = lockSnap.apply(snap)
    lockSnap.undo[key] = (keepUndo and count > 0) and before or nil
    notifyPlayerOrAll("Блок «" .. LOCK_GROUP_BY_KEY[key].label .. "»: " .. verb .. " — [b]" .. count .. "[/b].", color, {0.85,0.95,1})
end

function lockSnap.menu(color)
    local labels, actions = {}, {}
    for _, group in ipairs(LOCK_GROUPS) do
        local key = group.key
        if sheetState.locks[key] ~= true then
            local unlockSnap = sheetState.lockSnap ~= nil and sheetState.lockSnap[key] or nil
            local loadSnap = lockSnap.loaded[key]
            if loadSnap ~= nil and unlockSnap ~= nil and lockSnap.same(loadSnap, unlockSnap) then loadSnap = nil end
            for _, option in ipairs({{unlockSnap, "с момента разблокировки"}, {loadSnap, "с момента загрузки листа"}}) do
                local snap = option[1]
                local count = snap ~= nil and lockSnap.diff(snap) or 0
                if count > 0 then
                    labels[#labels + 1] = "Восстановить: " .. group.label .. " (" .. option[2] .. ", изменено полей: " .. count .. ")"
                    actions[#actions + 1] = function(c) lockSnap.run(key, snap, c, "восстановлено полей", true) end
                end
            end
        end
    end
    for _, group in ipairs(LOCK_GROUPS) do
        local key = group.key
        local before = lockSnap.undo[key]
        if before ~= nil then
            labels[#labels + 1] = "Отменить восстановление: " .. group.label
            actions[#actions + 1] = function(c) lockSnap.run(key, before, c, "восстановление отменено, полей", false) end
        end
    end
    if #labels == 0 then
        notifyPlayerOrAll("Нечего восстанавливать: разблокированные блоки совпадают со снимками на момент загрузки листа и разблокировки.", color, {0.85,0.95,1})
        return
    end
    local player = getPlayerObject(color)
    if player == nil then return end
    pcall(function()
        player.showOptionsDialog("Блоки листа: восстановление", labels, 1, function(_, index, callbackColor)
            local action = actions[tonumber(index)]
            if action ~= nil then action(callbackColor or color) end
        end)
    end)
end

-- Переключает блокировку группы через чекбокс на поверхности листа.
-- Значения сначала синхронизируются с sheetState, после чего editInput меняет
-- только rotation/scale полей выбранной группы. Индексы Input остаются прежними;
-- остальные поля, кнопки и счётчики не затрагиваются.
local function toggleInputLockGroup(groupKey, playerColor)
    local group = LOCK_GROUP_BY_KEY[groupKey]
    if group == nil or lockTransitions[groupKey] == true then return end

    -- Блок сейчас заблокирован, значит его разблокируют: запоминаем поля до синхронизации живого текста.
    if sheetState.locks ~= nil and sheetState.locks[groupKey] == true then lockSnap.take(groupKey) end

    syncLiveInputValuesToState()

    sheetState.locks = sheetState.locks or {}
    local wasLocked = sheetState.locks[groupKey] == true
    local shouldLock = not wasLocked

    local targetRotation = shouldLock and LOCK_FLIP_ROTATION or UNLOCK_ROTATION
    local targetScale = shouldLock and getLockedInputScale() or buttonScale
    local fields = {}

    -- Сначала собираем все индексы. Если реестр неполон, состояние не меняем.
    for _, field in ipairs(getLockGroupFields(groupKey)) do
        local index = UI.inputs["textbox:" .. field.id]
        if index == nil then
            notifyPlayerOrAll(
                "Не удалось переключить блокировку «" .. group.label .. "»: не найдено поле «" .. field.id .. "».",
                playerColor, {1,0.4,0.3}
            )
            return
        end
        fields[#fields + 1] = {id = field.id, index = index}
    end

    if #fields == 0 and group.counter_only ~= true then
        notifyPlayerOrAll("Для группы «" .. group.label .. "» не найдено полей ввода.", playerColor, {1,0.4,0.3})
        return
    end

    -- Массовые editInput разносим по кадрам: один клик больше не меняет десятки
    -- нативных элементов интерфейса синхронно. Пока идёт переход, ввод блокируется
    -- логически; состояние блокировки сохраняется только после успешного завершения.
    lockTransitions[groupKey] = true
    local changedFields = {}
    local cursor = 1

    local function finishSuccess()
        sheetState.locks[groupKey] = shouldLock
        updateSave()
        if refreshResourceCounterLockVisuals ~= nil then
            refreshResourceCounterLockVisuals(groupKey)
        end

        local buttonUpdated = editButtonByKey("input_lock:" .. groupKey, {
            label = shouldLock and "[X]" or "[ ]",
            color = shouldLock and {0.85,0.55,0.55} or buttonColor,
            tooltip = (shouldLock and "Разблокировать: " or "Заблокировать ввод: ") .. group.label,
        })
        lockTransitions[groupKey] = nil

        if not buttonUpdated then
            sendThemedToAll("IM-лист: блокировка «" .. group.label .. "» изменена, но не удалось обновить вид чекбокса.", {1,0.65,0.3})
        end

        notifyInfo(
            shouldLock and ("Блокировка «" .. group.label .. "» включена.")
                or ("Блокировка «" .. group.label .. "» снята."),
            playerColor,
            {0.85,0.95,1}
        )
    end

    local function rollbackAfterFailure(failedId, failure)
        local rollbackRotation = wasLocked and LOCK_FLIP_ROTATION or UNLOCK_ROTATION
        local rollbackScale = wasLocked and getLockedInputScale() or buttonScale
        local rollbackCursor = 1

        local function rollbackBatch()
            for _ = 1, 5 do
                local changed = changedFields[rollbackCursor]
                if changed == nil then break end
                pcall(function()
                    IM_S1_Fields.edit({
                        index = changed.index,
                        rotation = {rollbackRotation[1], rollbackRotation[2], rollbackRotation[3]},
                        scale = {rollbackScale[1], rollbackScale[2], rollbackScale[3]},
                    })
                end)
                rollbackCursor = rollbackCursor + 1
            end

            if rollbackCursor <= #changedFields then
                Wait.frames(rollbackBatch, 1)
            else
                lockTransitions[groupKey] = nil
                reportSheet1Error("IMLock.toggle / откат " .. tostring(failedId), failure)
                notifyPlayerOrAll(
                    "Не удалось изменить блокировку поля «" .. failedId .. "»: " .. tostring(failure),
                    playerColor, {1,0.4,0.3}
                )
            end
        end

        rollbackBatch()
    end

    local function applyBatch()
        for _ = 1, 5 do
            local field = fields[cursor]
            if field == nil then break end

            local ok, err = pcall(function()
                IM_S1_Fields.edit({
                    index = field.index,
                    rotation = {targetRotation[1], targetRotation[2], targetRotation[3]},
                    scale = {targetScale[1], targetScale[2], targetScale[3]},
                })
            end)
            if not ok then
                if type(field.index)=="string" then changedFields[#changedFields+1]=field end
                rollbackAfterFailure(field.id, err)
                return
            end

            changedFields[#changedFields + 1] = field
            cursor = cursor + 1
        end

        if cursor <= #fields then
            Wait.frames(applyBatch, 1)
        else
            finishSuccess()
        end
    end

    applyBatch()
end
-- Один видимый чекбокс на каждую группу. Чекбоксы находятся на лицевой
-- стороне листа и остаются доступными даже при заблокированном Input-блоке.
local function createInputLockCheckboxes()
    for _, group in ipairs(LOCK_GROUPS) do
        local isLocked = sheetState.locks ~= nil and sheetState.locks[group.key] == true
        local groupKey = group.key
        local funcName = "inputLock_" .. groupKey
        self.setVar(funcName, function(_, playerColor)
            toggleInputLockGroup(groupKey, playerColor)
        end)

        createRegisteredButton("input_lock:" .. groupKey, {
            click_function = funcName,
            function_owner = self,
            label = isLocked and "[X]" or "[ ]",
            position = group.pos,
            scale = buttonScale,
            width = 280,
            height = 280,
            font_size = 160,
            color = isLocked and {0.85,0.55,0.55} or buttonColor,
            font_color = buttonFontColor,
            tooltip = (isLocked and "Разблокировать: " or "Заблокировать ввод: ") .. group.label,
        })
    end
end

local TALENT_AUTOMATION_MODE_LABELS = {
    off = "Отключено",
    auto = "Автоматически",
    ask = "Спрашивать каждый раз",
}

local function showTalentAutomationModeDialog(playerColor)
    if IMMASTER_MODE == true or type(IMTalent) ~= "table" then return end
    if type(IMTalent.isApplicationPending) == "function" and IMTalent.isApplicationPending() then
        sendThemedToColor("Дождитесь завершения выбора эффектов талантов перед сменой режима.", playerColor, {1,0.8,0.3})
        return
    end
    local player = getPlayerObject(playerColor)
    if player == nil then return end
    local modes = {"off", "auto", "ask"}
    local options = {"Отключено", "Автоматически", "Спрашивать каждый раз"}
    local current = IMTalent.getAutomationMode()
    local defaultIndex = current == "off" and 1 or (current == "auto" and 2 or 3)
    player.showOptionsDialog(
        "Применение эффектов талантов",
        options,
        defaultIndex,
        function(_, selectedIndex, callbackColor)
            local index = tonumber(selectedIndex)
            local mode = index and modes[index] or nil
            local recipient = callbackColor or playerColor
            if type(IMTalent.isApplicationPending) == "function" and IMTalent.isApplicationPending() then
                sendThemedToColor("Дождитесь завершения выбора эффектов талантов перед сменой режима.", recipient, {1,0.8,0.3})
                return
            end
            if mode == nil or not IMTalent.setAutomationMode(mode) then
                sendThemedToColor("Не удалось изменить режим применения талантов.", recipient, {1,0.4,0.3})
                return
            end
            sendThemedToColor("Режим применения талантов: " .. TALENT_AUTOMATION_MODE_LABELS[mode] .. ".",
                recipient, {0.8,0.95,1})
            createDiceSpawnContextMenu()
        end
    )
end

local showSheetSettingsDialog

-- Привязка пары листов к цвету игрока хранится только на List1.
-- Обычный игрок может назначить/снять только собственную привязку; Black может
-- подготовить любую пару и назначить ей любой игровой цвет.
function IMSheetOwnerColor.label(color)
    if color == "Black" then return "Мастер (Black)" end
    local player = getPlayerObject(color)
    local seated = false
    if player ~= nil then pcall(function() seated = player.seated == true end) end
    return tostring(color) .. (seated and " · игрок за столом" or " · место свободно")
end

function IMSheetOwnerColor.showDialog(playerColor)
    if IMMASTER_MODE == true or type(sheetState) ~= "table" then return false end
    local actor = type(playerColor) == "string" and playerColor or ""
    local current = IMSheetOwnerColor.normalize(sheetState.playerColor)
    if actor ~= "Black" and current ~= nil and current ~= actor then
        sendThemedToColor("Эту привязку может изменить только Мастер или игрок назначенного цвета (" .. current .. ").", actor, {1, 0.65, 0.3})
        return false
    end

    local colors = {}
    if actor == "Black" then
        local ok, available = pcall(function() return Player.getColors() end)
        if ok and type(available) == "table" then
            for _, color in ipairs(available) do
                color = IMSheetOwnerColor.normalize(color)
                if color ~= nil and color ~= "Black" then colors[#colors + 1] = color end
            end
        end
        -- Stable fallback for TTS versions which do not expose getColors().
        if #colors == 0 then
            for _, color in ipairs({"White", "Brown", "Red", "Orange", "Yellow", "Green", "Teal", "Blue", "Purple", "Pink",
                "Navy", "Pine", "Mint", "Tan", "Sky", "Plum"}) do
                colors[#colors + 1] = color
            end
        end
        colors[#colors + 1] = "Black"
    else
        local ownColor = IMSheetOwnerColor.normalize(actor)
        if ownColor ~= nil and ownColor ~= "Black" then colors[1] = ownColor end
    end
    if #colors == 0 then
        sendThemedToColor("Не удалось определить доступный цвет игрока. Привязка не изменена.", actor, {1, 0.65, 0.3})
        return false
    end

    local options, selected = {}, {}
    for _, color in ipairs(colors) do
        options[#options + 1] = IMSheetOwnerColor.label(color) .. (current == color and " ✓" or "")
        selected[#selected + 1] = color
    end
    if actor == "Black" or current == actor then
        options[#options + 1] = "Снять привязку" .. (current == nil and " ✓" or "")
        selected[#selected + 1] = false
    end
    options[#options + 1] = "Назад"
    selected[#selected + 1] = nil

    local player = getPlayerObject(actor)
    if player == nil then return false end
    local title = "Цвет игрока · " .. (current and IMSheetOwnerColor.label(current) or "не привязан")
    pcall(function()
        player.showOptionsDialog(title, options, 1, function(_, index, callbackColor)
            local choice = selected[tonumber(index)]
            if choice == nil then return end
            local who = callbackColor or actor
            local latest = IMSheetOwnerColor.normalize(sheetState.playerColor)
            if who ~= "Black" and latest ~= nil and latest ~= who then
                sendThemedToColor("Привязка уже изменилась другим участником. Откройте настройки заново.", who, {1, 0.65, 0.3})
                return
            end
            if who ~= "Black" and choice ~= false and choice ~= who then
                sendThemedToColor("Игрок может назначить только собственный цвет.", who, {1, 0.65, 0.3})
                return
            end
            local nextColor
            if choice ~= false then nextColor = choice end
            if latest == nextColor then
                showSheetSettingsDialog(who)
                return
            end
            sheetState.playerColor = nextColor
            -- updateSave() invokes the existing revision notifier once; do not
            -- pre-advance it here or the linked List2 would miss the wake-up.
            updateSave()
            local message = nextColor and ("Пара List1 + List2 привязана к цвету " .. nextColor .. ".")
                or "Привязка пары List1 + List2 к цвету игрока снята."
            sendThemedToColor(message, who, {0.7, 1, 0.7})
            showSheetSettingsDialog(who)
        end)
    end)
    return true
end

-- Диалог «Настройки…»: единая точка входа для эксплуатационных параметров листа.
-- Восстановление блоков намеренно остаётся отдельным пунктом контекстного меню.
showSheetSettingsDialog = function(playerColor)
    local player = getPlayerObject(playerColor)
    if player == nil then return end

    local options = {}
    local actions = {}
    local function addOption(label, action)
        options[#options + 1] = label
        actions[#options] = action
    end

    if IMMASTER_MODE ~= true then
        local ownerColor = IMSheetOwnerColor.normalize(sheetState.playerColor)
        addOption("Игрок: " .. (ownerColor and IMSheetOwnerColor.label(ownerColor) or "не привязан") .. "…",
            function(color) IMSheetOwnerColor.showDialog(color) end)
    end

    local chatColorLabel = sheetState.chatColorHex ~= nil
        and ("Цвет сообщений: #" .. sheetState.chatColorHex)
        or "Цвет сообщений: по цвету листа"
    addOption(chatColorLabel .. "…", function(color) showChatColorDialog(color) end)

    addOption(
        sheetState.quietMode == true and "Включить оповещения" or "Отключить оповещения",
        function(color) toggleQuietMode(color) end
    )

    addOption("Задать точку броска кубиков", function(color) onClickSetDiceSpawnPoint(color) end)
    if sheetState.diceSpawnPoint ~= nil then
        addOption("Сбросить точку броска кубиков", function(color) onClickResetDiceSpawnPoint(color) end)
    end

    addOption("Время жизни кубиков: " .. describeDiceLifetime(), function(color)
        showDiceLifetimeDialog(color)
    end)

    if IMMASTER_MODE ~= true and type(IMTalent) == "table" and type(IMTalent.getAutomationMode) == "function" then
        local mode = IMTalent.getAutomationMode()
        addOption("Таланты: " .. (TALENT_AUTOMATION_MODE_LABELS[mode] or "Спрашивать каждый раз") .. "…",
            function(color) showTalentAutomationModeDialog(color) end)
    end

    for _,source in ipairs({"AM","INQ"}) do
        local name=source=="AM" and "Арсеналы Махария" or "Руководство по Инквизиции"
        local enabled=IM_API_catalogSources()[source]
        addOption("Каталог · "..name.." · "..(enabled and "вкл." or "выкл."),function(color)
            IM_API_catalogSources({source=source,enabled=not IM_API_catalogSources()[source]})
            Wait.frames(function() showSheetSettingsDialog(color) end,1)
        end)
    end
    addOption("Справка по листу", function(color) showSheetHelp(color) end)

    pcall(function()
        player.showOptionsDialog("Настройки листа", options, 1, function(_, index, callbackColor)
            local action = actions[tonumber(index)]
            if action ~= nil then action(callbackColor or playerColor) end
        end)
    end)
end

-- Пересобирает контекстное меню листа: настройки сгруппированы в одном диалоге,
-- а восстановление блоков оставлено отдельной командой.
function createDiceSpawnContextMenu()
    self.clearContextMenu()
    self.addContextMenuItem("Настройки…", function(playerColor)
        showSheetSettingsDialog(playerColor)
    end)
    if IMMASTER_MODE ~= true then
        self.addContextMenuItem("Порча · источники и преображение…", IMCorruption.menu)
    end
    self.addContextMenuItem("Блоки: восстановить после разблокировки…", function(playerColor)
        lockSnap.menu(playerColor)
    end)
end

-- Переключает тихий режим для всего листа. Ответ на сам переключатель выводится всегда
-- (printToColor, а не printInfo*), иначе включение режима выглядело бы как «ничего не произошло».
function toggleQuietMode(playerColor)
    sheetState.quietMode = not (sheetState.quietMode == true)
    updateSave()
    createDiceSpawnContextMenu() -- обновляет название пункта
    sendThemedToColor(
        sheetState.quietMode
            and "Оповещения отключены: скрыты необязательные сообщения; результаты бросков Broadcast, ошибки, отказы и прямые ответы остаются."
            or "Оповещения включены.",
        playerColor, {1,1,1}
    )
end

function showSheetHelp(playerColor)
    local helpText = table.concat({
        "IM — быстрые действия листа",
        "",
        "Характеристика: Current = Start + улучшения × 1 (обычный предел 60).",
        "Умение: Total = характеристика + улучшения × 5 (до 4 улучшений).",
        "Специализация: Total = итог выбранного умения + улучшения × 5 (до 4).",
        "Кнопки d100 бросают физические кубики TTS; результаты показываются двумя последовательными Broadcast-строками.",
        "Кнопки −30 / −20 / −10 / +0 / +20 / +40 / +60 — быстрые пресеты сложности (стр. 188); произвольное значение — ПКМ по индикатору «Сложность».",
        "Чекбоксы слева от блоков листа блокируют и разблокируют ручной ввод; текст сохраняется.",
        "Блоки: значения полей блока запоминаются при загрузке листа и при разблокировке чекбоксом; ПКМ по листу → «Блоки: восстановить после разблокировки…» возвращает разблокированный блок к одному из этих состояний (можно отменить).",
        "Соляры: ЛКМ по значению публикует сумму в общий чат; ПКМ задаёт точное число. Кнопки −100/−10/−5/−1 и +1/+5/+10/+100 изменяют счётчик.",
        "Автоматизация талантов: Отключено — эффекты не применяются; Автоматически — подходят все совпавшие эффекты; Спрашивать каждый раз — перед броском показан общий список с отмеченными по умолчанию эффектами.",
        "Три дополнительные валюты имеют редактируемые названия и счётчики: ЛКМ публикует текущее значение в общий чат, ПКМ задаёт точное число.",
        "Блокировки валют независимы: отдельно Соляры и общей кнопкой все три другие валюты.",
        "ЛКМ по кнопке проверки d100 — бросок сразу; ПКМ — системный выбор обычной проверки, преимущества или помехи ×1–3.",
        "Преимущество/помеха меняет разряды d100; второй и далее источник даёт ±10 к цели (стр. 189).",
        "По умолчанию сложность и выбранное условие одноразовые; кнопка режима переключает их на постоянные.",
        "Триумф/фиаско (дубль) отслеживаются только в проверках Боя и Стрельбы (стр. 213).",
        "Судьба: «Потратить Судьбу» уменьшает «Текущие»; «Новое задание» запускает общее подтверждение пары и восстанавливает «Текущие» до «Всего» вместе со сбросом сессионных ресурсов листа 2.",
        "Опыт: «Свободно» — ЛКМ добавить ОО, ПКМ удалить без траты; «Потрачено» — ЛКМ перенести ОО из свободного запаса, ПКМ очистить счётчик. Оба счётчика не блокируются чекбоксами.",
        "Порча — счётчик с кнопками «−»/«+»; ЛКМ по значению публикует Порчу в общий чат, ПКМ задаёт точное число.",
        "Порог риска Порчи = бонус Выносливости + бонус Силы воли.",
        "Настройки (ПКМ по листу → «Настройки…»): цвет сообщений, точка броска кубиков, время жизни кубиков, тихий режим и справка. Для точки броска наведите курсор на место и нажмите Tab; время жизни: пусто — по умолчанию, отрицательное число — не удалять.",
        "Тихий режим находится в ПКМ → «Настройки…»: подтверждения, предупреждения и подсказки не выводятся; результаты бросков, ошибки, отказы и прямые ответы остаются.",
        "Цвет сообщений: ПКМ → «Настройки…» → пункт «Цвет сообщений» открывает ввод HEX RRGGBB или #RRGGBB; пустое поле возвращает цвет объекта-листа. В d100 успех выделяется зелёным, провал красным, КУ и значение кубика жёлтым, триумф золотым, фиаско красным; имя игрока окрашивается в цвет его фишки.",
        "Таланты: кнопка «+» рядом с блокировкой открывает каталог (ЛКМ — добавить, ПКМ — очистить выбранную строку). Кнопка «i» показывает полное описание при наведении; ЛКМ отправляет его в общий чат, ПКМ — только нажавшему игроку. Краткую выжимку можно редактировать — механика таланта определяется по названию и не меняется.",
        "Связь с листом 2: на листе 2 ПКМ → «Связь с листом 1…» → «Привязать к листу (Tab)», затем наведите курсор на этот лист и нажмите Tab. Требуется IM_SHEET1_API v39 или новее; для превосходства в обычных проверках и API Судьбы — возможности v40; дешёвая проверка ревизии доступна с v41; синхронизация цвета чата листа 2 — API v42. После клонирования листа 1 связь нужно создать заново.",
    }, "\n")
    sendThemedToColor(helpText, playerColor, {1,1,1})
end




--=====================================================================
--Обработчики кликов: броски (roll)
--=====================================================================

-- Значение преимущества/помехи, выбранное в системном диалоге TTS.
-- 0 — обычная проверка; положительное — преимущество; отрицательное — помеха.
local PERCENTILE_CONDITION_OPTIONS = {
    "Обычная проверка",
    "Преимущество ×1",
    "Преимущество ×2",
    "Преимущество ×3",
    "Помеха ×1",
    "Помеха ×2",
    "Помеха ×3",
}
local PERCENTILE_CONDITION_BY_INDEX = {0, 1, 2, 3, -1, -2, -3}
local PERCENTILE_CONDITION_BY_LABEL = {}
local PERCENTILE_CONDITION_INDEX_BY_VALUE = {}
for index, label in ipairs(PERCENTILE_CONDITION_OPTIONS) do
    PERCENTILE_CONDITION_BY_LABEL[label] = PERCENTILE_CONDITION_BY_INDEX[index]
    PERCENTILE_CONDITION_INDEX_BY_VALUE[PERCENTILE_CONDITION_BY_INDEX[index]] = index
end

-- Единый порядок получения цели d100: сначала редактируемое поле,
-- затем вычисляемое отображаемое значение. nil означает, что цель не задана.
local function getPercentileBaseTarget(targetId)
    if targetId == nil then return nil end
    local baseTarget = tonumber(getTextboxValueById(targetId))
    if baseTarget == nil then
        baseTarget = tonumber(getDisplayValueById(targetId))
    end
    return baseTarget
end

-- Показывает штатный dropdown TTS. Состояние меняется только после OK;
-- закрытие/отмена окна не запускает бросок и ничего не изменяет.
function showPercentileConditionDialog(player_color, onSelected, targetId, testLabel)
    if type(IMTalent) == "table" and type(IMTalent.isApplicationPending) == "function"
        and IMTalent.isApplicationPending() then
        sendThemedToColor("Дождитесь завершения выбора эффектов талантов.", player_color, {1,0.8,0.3})
        return false
    end
    -- Проверяем цель до показа окна, чтобы незаполненная проверка не оставляла
    -- выбранное преимущество/помеху в состоянии листа.
    if targetId ~= nil then
        local baseTarget = getPercentileBaseTarget(targetId)
        if baseTarget == nil then
            notifyPlayerOrAll(
                "IM-лист: «" .. tostring(testLabel or targetId) .. "» — целевое значение не задано " ..
                "(заполните характеристику и улучшения). Кубики не брошены.",
                player_color, {1,0.8,0.3}
            )
            return false
        end
    end

    local player = getPlayerObject(player_color)
    if player == nil then
        sendThemedToColor("Не удалось открыть выбор условия проверки: игрок не найден.", player_color, {1,0.4,0.3})
        return
    end

    local current = math.floor(tonumber(sheetState.rollAdvantage) or 0)
    current = math.max(-3, math.min(3, current))
    local defaultIndex = PERCENTILE_CONDITION_INDEX_BY_VALUE[current] or 1

    local ok, err = pcall(function()
        player.showOptionsDialog(
            "Выберите условие для этой проверки d100:",
            PERCENTILE_CONDITION_OPTIONS,
            defaultIndex,
            function(selectedText, selectedIndex, callbackColor)
                if type(IMTalent) == "table" and type(IMTalent.isApplicationPending) == "function"
                    and IMTalent.isApplicationPending() then
                    sendThemedToColor("Дождитесь завершения выбора эффектов талантов.", callbackColor or player_color, {1,0.8,0.3})
                    return
                end
                local optionIndex = tonumber(selectedIndex)
                local condition = optionIndex and PERCENTILE_CONDITION_BY_INDEX[optionIndex] or nil
                if condition == nil then
                    condition = PERCENTILE_CONDITION_BY_LABEL[selectedText]
                end
                if condition == nil then
                    sendThemedToColor("Не удалось определить выбранное условие проверки. Бросок отменён.", callbackColor or player_color, {1,0.4,0.3})
                    return
                end

                -- В одноразовом режиме performPercentileTest() использует этот
                -- снимок и сбрасывает его после проверки. В постоянном режиме
                -- значение остаётся в sheetState и применяется к следующим броскам.
                sheetState.rollAdvantage = condition
                updateSave()
                updateRollOptionVisuals()
                updateRollTooltips()

                if type(onSelected) == "function" then
                    onSelected(callbackColor or player_color)
                end
            end
        )
    end)

    if not ok then
        sendThemedToColor("Не удалось открыть системный диалог проверки: " .. tostring(err), player_color, {1,0.4,0.3})
    end
end

-- Лист №2 ищется по сохранённому GUID; найденный объект кэшируется и перепроверяется при обращении.
local linkedSheet2Object = nil
local function getLinkedSheet2()
    local guid = sheetState and sheetState.linkedSheet2Guid or ""
    if guid == "" then return nil end
    if linkedSheet2Object ~= nil then
        -- Проверяем обе операции объекта под одной защитой: экземпляр мог быть
        -- уничтожен между getGUID() и isDestroyed() после удаления/перезагрузки листа.
        local ok, id, destroyed = pcall(function()
            return linkedSheet2Object.getGUID(), linkedSheet2Object.isDestroyed()
        end)
        if ok and id == guid and destroyed ~= true then return linkedSheet2Object end
        linkedSheet2Object = nil
    end
    local ok, obj = pcall(function() return getObjectFromGUID(guid) end)
    if ok and obj ~= nil then linkedSheet2Object = obj; return obj end
    return nil
end

local function getSecondSheetRollModifiers(context)
    local guid = (sheetState and type(sheetState.linkedSheet2Guid) == "string")
        and sheetState.linkedSheet2Guid or ""
    -- Лист 2 необязателен. Если привязки никогда не было, отсутствие модификаторов
    -- является штатным режимом. Если GUID сохранён, но объект недоступен, это ошибка связи.
    if guid == "" then return {} end
    local obj = getLinkedSheet2()
    if obj == nil then
        local err = "связанный лист 2 (" .. guid .. ") недоступен"
        reportSheet1Error("IM_API_getModifiers", err)
        return nil, err
    end
    local ok, result = pcall(function() return obj.call("IM_S2_getRollModifiers", context or {}) end)
    if not ok then
        reportSheet1Error("IM_API_getModifiers / IM_S2_getRollModifiers", result)
        return nil, tostring(result)
    end
    if type(result) ~= "table" then
        local err = "лист 2 вернул некорректный ответ модификаторов"
        reportSheet1Error("IM_API_getModifiers / IM_S2_getRollModifiers", err)
        return nil, err
    end
    return result
end

notifyLinkedSheet2Changed = function()
    -- Не будим лист 2, если опубликованное содержимое не изменилось.
    local changed = true
    if syncPublishedSnapshotRevision ~= nil then changed = syncPublishedSnapshotRevision() == true end
    if not changed then return false end
    local obj = getLinkedSheet2()
    if obj ~= nil then
        local ok, err = pcall(function() obj.call("IM_S2_onSheet1Changed") end)
        if not ok then reportSheet1Error("уведомление листа 2", err) end
    end
    return true
end

-- Возвращает снятые одноразовые сложность и преимущество/помеху, если бросок не состоялся.
local function restoreSavedRollModifiers(modifier, advantage)
    sheetState.rollModifier = modifier
    sheetState.rollAdvantage = advantage
    updateSave()
    updateModifierButtonVisuals()
    updateRollOptionVisuals()
    updateRollTooltips()
end

-- Формирует короткие строки проверки d100: действие, бросок/исход и дополнительные маркеры.
-- Важно: broadcastToAll сам выводит сообщение и на экран, и в игровой чат;
-- отдельный printToAll для успешных результатов больше не вызывается.
local function shortBroadcastText(value, maxChars)
    local text = tostring(value or ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    local limit = math.max(1, math.floor(tonumber(maxChars) or 42))
    local chars, count = {}, 0
    for char in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        count = count + 1
        if count > limit then
            local prefix = table.concat(chars)
            local lastSpace = prefix:match("^.*() ")
            if lastSpace ~= nil and lastSpace > 1 then prefix = prefix:sub(1, lastSpace - 1) end
            return prefix .. "…"
        end
        chars[#chars + 1] = char
    end
    return text
end

local function formatPercentileBroadcast(label, player_color, r)
    local talentDetail = type(IMTalent) == "table" and type(IMTalent.formatAppliedEffects) == "function"
        and IMTalent.formatAppliedEffects(r and r.talentEffects) or nil
    -- Если связанный лист 2 публикует общий formatter, используем единое ядро.
    -- Старые/несвязанные листы продолжают работать через короткий локальный fallback.
    local sharedObject = getLinkedSheet2()
    if sharedObject ~= nil then
        local apiOk, formatApi = pcall(function() return sharedObject.getVar("IM_S2_ROLL_FORMAT_API") end)
        if apiOk and tonumber(formatApi) ~= nil and tonumber(formatApi) >= 1 then
            local guidOk, ownGuid = pcall(function() return self.getGUID() end)
            if guidOk and type(ownGuid) == "string" and ownGuid ~= "" then
                local callOk, response = pcall(function()
                    return sharedObject.call("IM_S2_formatRollBroadcast", {
                        guid = ownGuid,
                        data = {name = label, color = player_color, titleHex = getRollTitleHex(label)},
                        result = r,
                        header = formatRollHeader(player_color),
                        advantageText = r and r.advantage ~= nil and describeAdvantage(r.advantage, true) or nil,
                    })
                end)
                if callOk and type(response) == "table" and response.ok == true
                    and type(response.first) == "string" and type(response.second) == "string" then
                    local third = response.third
                    if talentDetail ~= nil then
                        local talentText = "[B7C9D6]" .. shortBroadcastText(talentDetail, 180) .. "[-]"
                        third = type(third) == "string" and third ~= ""
                            and (third .. " · " .. talentText) or talentText
                    end
                    return response.first, response.second, third
                end
                local sharedError = callOk and type(response) == "table" and response.error or response
                reportSheet1Error("formatPercentileBroadcast / IM_S2_formatRollBroadcast",
                    sharedError or "лист 2 вернул некорректный формат сообщений")
            end
        end
    end

    local target = tonumber(r.target) or 0
    local first = formatRollHeader(player_color) .. chatText(" — ")
        .. "[b][" .. (getRollTitleHex(label) or "79C0FF") .. "]" .. shortBroadcastText(label, 42) .. "[-][/b]"
    local success = r.success == true
    local verdictColor = success and "77DD77" or "FF6B6B"
    local verdict = success and "УСПЕХ" or "ПРОВАЛ"
    local slText = tostring(r.slText or "0")
    -- Ноль КУ получает знак по исходу: +0 у успеха, -0 у провала.
    if slText == "0" then slText = success and "+0" or "-0" end
    local function yb(x) return "[FFDD55][b]" .. tostring(x) .. "[/b][-]" end
    local rollValue = math.floor(tonumber(r.value) or 0)
    local tens = tonumber(r.tens) or (math.floor(rollValue / 10) % 10)
    local units = tonumber(r.units) or (rollValue % 10)
    local second = "[C9D1D9]d100 = [-]" .. yb(rollValue)
        .. " [C9D1D9](d10 [-]" .. yb(tens) .. "[C9D1D9]/[-]" .. yb(units) .. "[C9D1D9])[-]"
        .. " [C9D1D9]/[-] " .. yb(target)
        .. " [C9D1D9]·[-] [" .. verdictColor .. "][b]" .. verdict .. "[/b][-]"
        .. " [C9D1D9]·[-] [" .. verdictColor .. "][b]КУ " .. slText .. "[/b][-]"

    local details = {}
    if r.advantage ~= nil and r.advantage ~= 0 then
        details[#details + 1] = shortBroadcastText(describeAdvantage(r.advantage, true), 80)
    end
    if r.swapped then details[#details + 1] = "Разряды изменены" end
    local basicOutcome = success and "Успех" or "Провал"
    if r.outcome ~= nil and r.outcome ~= basicOutcome then details[#details + 1] = shortBroadcastText(r.outcome, 80) end
    if r.auto == "success" then details[#details + 1] = "Автоуспех"
    elseif r.auto == "failure" then details[#details + 1] = "Автопровал"
    elseif r.conditionLimit then details[#details + 1] = "Ограничение состояния" end
    if r.triumph then details[#details + 1] = "ТРИУМФ"
    elseif r.fiasco then details[#details + 1] = "ФИАСКО" end
    if r.talentResourceError == true then details[#details + 1] = "Ресурс таланта не зафиксирован; эффект отменён" end
    if r.adjustSL ~= nil and r.adjustSL > 0 then details[#details + 1] = "Прев. +" .. tostring(r.adjustSL) end
    if r.bonusSL ~= nil and r.bonusSL ~= 0 then details[#details + 1] = "Снар. " .. formatSigned(r.bonusSL) end
    if talentDetail ~= nil then details[#details + 1] = shortBroadcastText(talentDetail, 180) end
    local third = #details > 0 and "[B7C9D6]" .. shortBroadcastText(table.concat(details, " · "), 400) .. "[-]" or nil
    return first, second, third
end

-- Небольшая очередь не даёт двум частям одного результата накладываться друг на друга
-- и сохраняет порядок сообщений, даже если два броска сделаны почти одновременно.
local rollBroadcastQueue = {}
local rollBroadcastQueueActive = false
local ROLL_BROADCAST_INTERVAL = 0.01
local MAX_ROLL_BROADCAST_CHARS = 112

local function visibleBroadcastChars(value)
    local plain = tostring(value or ""):gsub("%b[]", "")
    local count = 0
    for _ in plain:gmatch("[%z\1-\127\194-\244][\128-\191]*") do count = count + 1 end
    return count
end

local function enqueueRollBroadcastLine(message)
    if type(message) ~= "string" or message == "" then return end
    if visibleBroadcastChars(message) <= MAX_ROLL_BROADCAST_CHARS then
        rollBroadcastQueue[#rollBroadcastQueue + 1] = withBaseMessageColor(message)
        return
    end
    -- Если старый/внешний formatter передал длинную строку, снимаем rich-text
    -- разметку и переносим её максимум на три коротких публичных сообщения.
    local plain = message:gsub("%b[]", "")
    local lines, current, currentLen = {}, {}, 0
    local truncated = false
    for word in plain:gmatch("%S+") do
        local wordLen = visibleBroadcastChars(word)
        if wordLen > MAX_ROLL_BROADCAST_CHARS then
            word = shortBroadcastText(word, MAX_ROLL_BROADCAST_CHARS - 1)
            wordLen = visibleBroadcastChars(word)
        end
        local nextLen = currentLen + (currentLen > 0 and 1 or 0) + wordLen
        if nextLen > MAX_ROLL_BROADCAST_CHARS and #current > 0 then
            lines[#lines + 1] = table.concat(current, " ")
            if #lines >= 3 then truncated = true; break end
            current, currentLen = {word}, wordLen
        else
            current[#current + 1] = word
            currentLen = nextLen
        end
    end
    if not truncated and #current > 0 and #lines < 3 then lines[#lines + 1] = table.concat(current, " ") end
    if truncated and #lines > 0 then lines[#lines] = shortBroadcastText(lines[#lines], MAX_ROLL_BROADCAST_CHARS - 1) .. "…" end
    for _, line in ipairs(lines) do rollBroadcastQueue[#rollBroadcastQueue + 1] = withBaseMessageColor(line) end
end

local function sendNextRollBroadcast()
    if rollBroadcastQueueActive then return end
    local firstMessage = table.remove(rollBroadcastQueue, 1)
    if firstMessage == nil then return end

    rollBroadcastQueueActive = true
    local function sendMessage(message)
        local ok, err = pcall(function()
            -- Обычный текст использует цвет из настроек листа; вложенные смысловые
            -- цвета и цвет ника игрока остаются локальными тегами rich text.
            broadcastToAll(message, getMessageColor())
        end)
        if not ok then reportSheet1Error("sendNextRollBroadcast", err) end
    end

    local function drainSynchronously()
        -- При отсутствии Wait.time не вызываем sendNext рекурсивно на каждую строку:
        -- длинная очередь полностью очищается циклом без роста стека Lua.
        while #rollBroadcastQueue > 0 do
            sendMessage(table.remove(rollBroadcastQueue, 1))
        end
        rollBroadcastQueueActive = false
    end

    local continueQueue
    continueQueue = function()
        if #rollBroadcastQueue == 0 then
            rollBroadcastQueueActive = false
            return
        end
        if type(Wait) == "table" and type(Wait.time) == "function" then
            -- В TTS Wait.time отложенный. Синхронный shim или ошибка таймера
            -- переходят на итеративный fallback, не создавая рекурсию.
            local scheduling = true
            local firedSynchronously = false
            local function scheduledNext()
                if scheduling then
                    firedSynchronously = true
                    return
                end
                local nextMessage = table.remove(rollBroadcastQueue, 1)
                if nextMessage ~= nil then sendMessage(nextMessage) end
                continueQueue()
            end
            local scheduled = pcall(Wait.time, scheduledNext, ROLL_BROADCAST_INTERVAL)
            scheduling = false
            if scheduled and not firedSynchronously then return end
        end
        drainSynchronously()
    end

    sendMessage(firstMessage)
    continueQueue()
end

-- Единый вход для форматтеров d100/физических кубов. Эта функция нужна всем четырём
-- производственным путям ниже; без неё успешный бросок завершался nil-call до публикации.
local function broadcastRollPair(firstMessage, secondMessage, thirdMessage)
    enqueueRollBroadcastLine(firstMessage)
    enqueueRollBroadcastLine(secondMessage)
    enqueueRollBroadcastLine(thirdMessage)
    sendNextRollBroadcast()
end

-- Две строки для произвольного набора физических кубиков (в том числе запросов листа №2).
local function formatDiceGroupsBroadcast(args, groups, results)
    local rollKinds, resultParts = {}, {}
    for _, group in ipairs(groups or {}) do
        local name = tostring(group.name or "кубы")
        local diceType = tonumber(group.diceType)
        local count = math.max(1, math.floor(tonumber(group.diceCount) or 1))
        local kind = diceType ~= nil and ("d" .. tostring(diceType)) or name
        rollKinds[#rollKinds + 1] = kind .. (count > 1 and (" ×" .. tostring(count)) or "")

        local groupResult = results and results[name] or nil
        local values = groupResult and groupResult.values or nil
        if type(values) == "table" and #values > 0 then
            local rendered = {}
            for i, value in ipairs(values) do rendered[i] = tostring(value) end
            resultParts[#resultParts + 1] = name .. " = " .. table.concat(rendered, ", ")
        elseif groupResult and groupResult.digits then
            local digits = groupResult.digits[1] or {}
            resultParts[#resultParts + 1] = name .. " = " .. tostring(groupResult.total or 0)
                .. " (" .. tostring(digits.tens or 0) .. "/" .. tostring(digits.units or 0) .. ")"
        end
    end
    if #resultParts == 0 then return nil, nil, nil end
    local playerColor = args and (args.playerColor or args.player_color) or nil
    local label = args and (args.label or args.title or args.actionLabel) or nil
    if label == nil or tostring(label) == "" then label = "Бросок кубиков" end
    local first = formatRollHeader(playerColor) .. chatText(" — ")
        .. "[b][" .. (getRollTitleHex(label) or "79C0FF") .. "]" .. shortBroadcastText(label, 42) .. "[-][/b]"
    local second = "[C9D1D9]Кубы: [-][FFDD55][b]" .. shortBroadcastText(table.concat(rollKinds, " + "), 70) .. "[/b][-]"
    local third = "[C9D1D9]Результат: [-][FFDD55][b]" .. shortBroadcastText(table.concat(resultParts, " · "), 82) .. "[/b][-]"
    return first, second, third
end

-- Общая проверка d100. targetId — id значения с целью (cur_*, tot_*, spec_total_N).
-- opts (все необязательны): combat — Бой/Стрельба (триумф/фиаско по дублю); skill, attribute,
-- specialization, vision, hearing, movement, meleeAttack, rangedAttack, action, actionType,
-- category, escapeAction — контекст для состояний листа №2.
-- Порядок: цель → состояния листа №2 (малый страх требует вопроса игроку) → снятие одноразовых
-- модификаторов → физический бросок → разбор результата и 2–3 коротких Broadcast-сообщения.
-- Общий исполнитель d100 для локальных проверок и публичного API листа.
-- В вызывающем коде остаются различающиеся правила подготовки контекста,
-- а здесь единообразно выполняются: снимок одноразовых модификаторов,
-- физический бросок, восстановление при ошибке и расчёт результата.
local function executePercentileRoll(config, onSuccess, onFailure)
    config = config or {}

    local savedModifier = tonumber(config.savedModifier) or 0
    local savedAdvantage = math.floor(tonumber(config.savedAdvantage) or 0)
    local modifier = (tonumber(config.modifier) or 0) + savedModifier
    local advantage = (tonumber(config.advantage) or 0) + savedAdvantage
    local consumed = config.sticky ~= true and (savedModifier ~= 0 or savedAdvantage ~= 0)
    local modifiersRestored = false
    local talentPacket = type(config.talentPacket) == "table" and config.talentPacket.disabled ~= true
        and config.talentPacket or nil
    local talentReserved = false

    local function restoreConsumedModifiers()
        if consumed and not modifiersRestored then
            modifiersRestored = true
            restoreSavedRollModifiers(savedModifier, savedAdvantage)
        end
    end
    local function releaseTalentReservation()
        if talentReserved and talentPacket ~= nil then
            IMTalent.releaseAction(talentPacket)
            talentReserved = false
        end
    end

    if talentPacket ~= nil then
        local reserved, reserveError = IMTalent.reserveAction(talentPacket)
        if not reserved then return false, reserveError or "talent_reservation_failed" end
        talentReserved = true
    end
    if consumed then clearRollModifiers() end

    local function processResults(results)
        local callbackOk, callbackErr = pcall(function()
            local digits = results and results.d100 and results.d100.digits
                and results.d100.digits[1] or nil
            local tens = type(digits) == "table" and tonumber(digits.tens) or nil
            local units = type(digits) == "table" and tonumber(digits.units) or nil
            local validDigits = type(tens) == "number" and tens == math.floor(tens)
                and tens >= 0 and tens <= 9
                and type(units) == "number" and units == math.floor(units)
                and units >= 0 and units <= 9

            if results == nil or results.error ~= nil or not validDigits then
                restoreConsumedModifiers()
                releaseTalentReservation()
                if onFailure then
                    pcall(onFailure, results and results.error or config.missingDiceMessage or "no_d100")
                end
                return
            end

            local resolverInput = {
                baseTarget = tonumber(config.baseTarget),
                modifier = modifier,
                advantage = advantage,
                tens = tens,
                units = units,
                combat = config.combat == true,
                bonusSL = config.bonusSL,
                maxSL = config.maxSL,
                requiredRollMax = config.requiredRollMax,
                adjustSL = config.adjustSL,
                talentPacket = talentPacket,
            }
            local result = resolveTest(resolverInput)
            if talentReserved then
                local committed = IMTalent.commitAction(talentPacket, result)
                if committed then
                    talentReserved = false
                else
                    releaseTalentReservation()
                    -- Если резерв оказался повреждён/изменён извне, применяем только
                    -- базовые правила броска: бесплатный эффект недопустим.
                    resolverInput.talentPacket = nil
                    result = resolveTest(resolverInput)
                    result.talentResourceError = true
                    reportSheet1Error("IMTalent.commitAction", "резерв ресурса не удалось зафиксировать")
                end
            end
            if results.source == nil then
                results.source = config.virtualDice == true and "virtual" or "physical"
            end
            if onSuccess then
                local successCallbackOk, successCallbackErr = pcall(onSuccess, result, results)
                if not successCallbackOk then
                    reportSheet1Error("executePercentileRoll / onSuccess", successCallbackErr)
                end
            end
        end)
        if not callbackOk then
            restoreConsumedModifiers()
            releaseTalentReservation()
            reportSheet1Error("executePercentileRoll / обработка результата", callbackErr)
            if onFailure then pcall(onFailure, "roll_callback_error") end
        end
    end

    local started, startError = pcall(function()
        if config.virtualDice == true then
            local value = math.random(1, 100)
            if type(value) ~= "number" or value ~= math.floor(value) or value < 1 or value > 100 then
                error("invalid_virtual_d100")
            end
            local tens = math.floor(value / 10) % 10
            local units = value % 10
            processResults({
                d100 = {digits = {{tens = tens, units = units}}, values = {value}, total = value},
                source = "virtual",
            })
        else
            rollPhysicalDiceGroups(
                {{name = "d100", diceType = 100, diceCount = 1}},
                processResults
            )
        end
    end)

    if not started then
        restoreConsumedModifiers()
        releaseTalentReservation()
        return false, startError
    end
    return true
end

-- Общая точка выбора эффектов для обоих источников d100.
-- Важно: executor вызывается только после выбора/пропуска, поэтому до этого
-- момента одноразовые модификаторы и ресурсы талантов не резервируются.
local function executePercentileRollWithTalentChoice(config, playerColor, onSuccess, onFailure, onStartFailure)
    if type(config) ~= "table" then return false, "invalid_roll_config" end
    local accepted, requestError = IMTalent.requestApplication(config.talentPacket, playerColor, function(selectedPacket)
        config.talentPacket = selectedPacket
        local callOk, started, startError = pcall(executePercentileRoll, config, onSuccess, onFailure)
        if not callOk then
            if type(reportSheet1Error) == "function" then
                reportSheet1Error("executePercentileRollWithTalentChoice", started)
            end
            if type(onStartFailure) == "function" then pcall(onStartFailure, "roll_executor_error") end
            return
        end
        if not started and type(onStartFailure) == "function" then
            local failureOk, failureErr = pcall(onStartFailure, startError or "roll_start_failed")
            if not failureOk and type(reportSheet1Error) == "function" then
                reportSheet1Error("executePercentileRollWithTalentChoice / onStartFailure", failureErr)
            end
        end
    end)
    return accepted, requestError
end

function performPercentileTest(label, targetId, player_color, opts)
    opts = type(opts) == "table" and opts or {}
    local completionCallback = type(opts.onComplete) == "function" and opts.onComplete or nil
    local completionCalled = false
    local function complete(details)
        if completionCalled then return end
        completionCalled = true
        if completionCallback ~= nil then
            local ok, err = pcall(completionCallback, details or {})
            if not ok and type(reportSheet1Error) == "function" then
                reportSheet1Error("performPercentileTest / onComplete", err)
            end
        end
    end
    local baseTarget = getPercentileBaseTarget(targetId)

    -- Цель проверяем ДО броска, чтобы не тратить физический бросок впустую.
    if baseTarget == nil then
        notifyPlayerOrAll(
            "IM-лист: «" .. tostring(label) .. "» — целевое значение не задано " ..
            "(заполните характеристику и улучшения). Кубики не брошены.",
            player_color, {1,0.8,0.3}
        )
        complete({started=false, error="target_missing"})
        return
    end

    -- Снимок листа 1 делается до обращения к листу 2, как и в прежней реализации.
    -- Служебная реакция не должна случайно поглотить модификаторы следующего обычного броска.
    local savedModifier = opts.ignorePendingRollModifiers == true and 0
        or (tonumber(sheetState.rollModifier) or 0)
    local savedAdvantage = opts.ignorePendingRollModifiers == true and 0
        or math.floor(tonumber(sheetState.rollAdvantage) or 0)
    local targetInfo = ROLL_TARGET_INFO[targetId] or {}
    local inferredSkill = opts.skill or targetInfo.skill
    local inferredSkillData = inferredSkill and IM_SKILL_BY_KEY[inferredSkill] or nil
    local inferredAttribute = opts.attribute
        or (inferredSkillData and ATTRIBUTE_BY_CHAR_ID[inferredSkillData.characteristic_id])
        or targetInfo.attribute
    local isMelee = opts.meleeAttack == true or targetId == "tot_melee"
    local isRanged = opts.rangedAttack == true or targetId == "tot_ranged"
    local conditionContext = {label = label, targetId = targetId,
        combat = opts.combat == true, action = (opts.action == true or opts.combat == true),
        actionType = opts.actionType, category = opts.category or (isMelee and "melee_attack" or (isRanged and "ranged_attack" or "test")),
        attribute = inferredAttribute, skill = inferredSkill, specialization = opts.specialization,
        vision = opts.vision == true, hearing = opts.hearing == true,
        movement = opts.movement == true, meleeAttack = isMelee, rangedAttack = isRanged,
        fearSourceRelated = opts.fearSourceRelated, escapeAction = opts.escapeAction == true,
        rollRequest = true, playerColor = player_color, offerLuck=opts._luckPrepared~=true, spiritSense=opts.spiritSense,
        corruptionResistance = opts.corruptionResistance}
    local conditionMods, conditionError = getSecondSheetRollModifiers(conditionContext)
    if conditionMods == nil then
        notifyPlayerOrAll("Проверка отменена: не удалось получить состояния со второго листа. Восстановите связь и повторите бросок.",
            player_color, {1,0.55,0.3})
        reportSheet1Error("performPercentileTest / модификаторы состояний", conditionError)
        complete({started=false, error="condition_modifiers_unavailable"})
        return
    end

    -- Малый страх даёт помеху на проверки против источника, но лист не знает
    -- сюжетный контекст конкретной проверки. Спрашиваем игрока перед броском.
    if conditionMods.requiresFearSourcePrompt == true and opts._fearPrompted ~= true then
        local player = getPlayerObject(player_color)
        if player == nil then
            notifyPlayerOrAll("Активен малый страх. Уточните, связана ли проверка с его источником, затем повторите бросок.",
                player_color, {1,0.8,0.3})
            complete({started=false, error="fear_source_player_unavailable"})
            return
        end
        local promptOk, promptError = pcall(function()
            player.showOptionsDialog(
                "Связана ли проверка с источником страха?",
                {"Нет, не связана", "Да, против источника страха"},
                1,
                function(_, selectedIndex, callbackColor)
                    local nextOpts = {}
                    for key, value in pairs(opts) do nextOpts[key] = value end
                    nextOpts.fearSourceRelated = (tonumber(selectedIndex) == 2)
                    nextOpts._fearPrompted = true
                    performPercentileTest(label, targetId, callbackColor or player_color, nextOpts)
                end
            )
        end)
        if not promptOk then
            reportSheet1Error("performPercentileTest / диалог источника страха", promptError)
            complete({started=false, error="fear_source_prompt_failed"})
        end
        return
    end

    if conditionMods.askSpiritSense then
        local player=getPlayerObject(player_color)
        if player then
            local answered=false
            local opened=pcall(function()
                player.showOptionsDialog("Духовное зрение · что ищете?",{"Другую цель","Демона или псайкера"},1,
                    function(_,index,color)
                        if answered then return end
                        answered=true
                        local nextOpts={}
                        for key,value in pairs(opts) do nextOpts[key]=value end
                        nextOpts.spiritSense=tonumber(index)==2
                        performPercentileTest(label,targetId,color or player_color,nextOpts)
                    end)
            end)
            if opened then return end
        end
    end
    if conditionMods.offerLuck==true and opts._luckPrepared~=true then
        local function resume(amount)
            local nextOpts={}
            for key,value in pairs(opts) do nextOpts[key]=value end
            nextOpts._luckPrepared,nextOpts._luckAmount=true,amount
            performPercentileTest(label,targetId,player_color,nextOpts)
        end
        if IMLuck.offer(conditionContext,player_color,resume) then return end
    end
    local modifier = 0
    if inferredAttribute == "str" or inferredSkill == "athletics" then
        local temporaryStrength, strengthError = IM_API_getTemporaryStrengthBonus()
        if temporaryStrength == nil then
            notifyPlayerOrAll("Проверка отменена: не удалось получить бонус силовой брони со второго листа. Восстановите связь и повторите бросок.",
                player_color, {1,0.55,0.3})
            reportSheet1Error("performPercentileTest / временная Сила", strengthError)
            complete({started=false, error="temporary_strength_unavailable"})
            return
        end
        modifier = modifier + temporaryStrength
    end
    if conditionMods.blockedAction == true or conditionMods.blockedMovement == true then
        notifyPlayerOrAll("Проверка отменена активным состоянием: " .. tostring(conditionMods.reason or "действие/движение запрещено") .. ".", player_color, {1,0.5,0.3})
        complete({started=false, error="blocked_by_condition"})
        return
    end
    modifier = modifier + (tonumber(conditionMods.modifier) or 0)
    local advantage = (tonumber(conditionMods.advantage) or 0)+(opts._luckAmount or 0)
    -- Снимок талантов относится только к этому действию и создаётся после всех уточнений контекста.
    local talentPacket = nil
    if opts.disableTalentEffects ~= true then
        talentPacket = IMTalent.collectForRoll(conditionContext)
    end

    local rollConfig = {
        baseTarget = baseTarget,
        savedModifier = savedModifier,
        savedAdvantage = savedAdvantage,
        modifier = modifier,
        advantage = advantage,
        sticky = sheetState.rollSticky == true,
        combat = opts.combat == true,
        bonusSL = conditionMods.bonusSL,
        adjustSL = conditionMods.adjustSL,
        maxSL = conditionMods.maxSL,
        requiredRollMax = conditionMods.requiredRollMax,
        talentPacket = talentPacket,
        missingDiceMessage = "нет данных кубиков",
    }

    local function publishResult(result)
        local successOk, successError = pcall(function()
            broadcastRollPair(formatPercentileBroadcast(label, player_color, result))
            -- [SHEET2 COMMIT HOOK] Только собственные броски листа 1 вызывают хук фиксации.
            -- IM_API_rollTest не вызывает его: там результат возвращается через replyFn,
            -- и лист 2 сам списывает consume, чтобы исключить двойное списание.
            local linked = getLinkedSheet2()
            if linked ~= nil then
                local flagOk, hasCommitHook = pcall(function() return linked.getVar("IM_S2_COMMIT_HOOK") end)
                if flagOk and hasCommitHook == true then
                    local hookOk, hookErr = pcall(function()
                        linked.call("IM_S2_onRollCommitted", {
                            guid = self.getGUID(),
                            context = conditionContext,
                            conditionMods = conditionMods,
                            result = result,
                        })
                    end)
                    if not hookOk then reportSheet1Error("IM_S2_onRollCommitted", hookErr) end
                end
            end
        end)
        if not successOk then
            reportSheet1Error("performPercentileTest / обработка результата", successError)
            complete({started=true, error="result_callback_error"})
        else
            complete({started=true, result=result})
        end
    end
    local accepted, requestError = executePercentileRollWithTalentChoice(rollConfig, player_color, function(result)
        local resourceToken=conditionMods.precognitionToken
        if resourceToken and IMPrecognition.offer(rollConfig, result, resourceToken, player_color, publishResult) then return end
        publishResult(result)
    end, function(err)
        local failureOk, failureError = pcall(function()
            local header = formatRollHeader(player_color)
            sendThemedToAll(header .. "\n[FF6B6B]Не удалось выполнить физический бросок: " ..
                tostring(err) .. "[-]", getMessageColor())
        end)
        if not failureOk then reportSheet1Error("performPercentileTest / ошибка броска", failureError) end
        complete({started=true, error=tostring(err)})
    end, function(startError)
        local startOk, startErrorMessage = pcall(function()
            if startError == "insufficient_resource" then
                notifyPlayerOrAll("Проверка отменена: недостаточно доступных использований таланта.",
                    player_color, {1,0.65,0.25})
            else
                notifyPlayerOrAll("Не удалось начать проверку: " .. tostring(startError) .. ".", player_color, {1,0.45,0.3})
                reportSheet1Error("performPercentileTest / запуск броска", startError)
            end
        end)
        if not startOk then reportSheet1Error("performPercentileTest / сообщение об ошибке запуска", startErrorMessage) end
        complete({started=false, error=tostring(startError or "roll_start_failed")})
    end)

    if not accepted then
        notifyPlayerOrAll("Не удалось открыть выбор эффектов талантов: " .. tostring(requestError or "unknown") .. ". Бросок не начат.",
            player_color, {1,0.45,0.3})
        complete({started=false, error=tostring(requestError or "talent_prompt_rejected")})
    end
end


function click_roll(i, player_color, alt_click)
    local data = SHEET_LAYOUT.roll[i]
    if data == nil then return end

    local header = formatRollHeader(player_color)

    -- Служебные кубы остаются обычными физическими бросками: преимущество и
    -- помеха применяются к проверкам d100, а не к отдельным броскам d20/d10/d6/d5.
    if data.sides ~= nil then
        rollPhysicalDiceGroups(
            {{name = "die", diceType = data.sides, diceCount = 1}},
            function(results)
                if results.error ~= nil then
                    sendThemedToAll(header .. "\n[FF6B6B]Не удалось выполнить физический бросок: " .. tostring(results.error) .. "[-]", getMessageColor())
                    return
                end
                local result = results.die.values[1] or 0

                local rollText
                if data.sides == 100 and results.die.digits ~= nil then
                    local digits = results.die.digits[1] or {}
                    rollText = chatText(string.format(
                        "d10 десятки=[b]%d[/b], единицы=[b]%d[/b] -> ",
                        digits.tens or 0,
                        digits.units or 0
                    )) .. "[FFDD55][b]" .. tostring(result) .. "[/b][-]"
                else
                    rollText = chatText("физический бросок = ") .. "[FFDD55][b]" .. tostring(result) .. "[/b][-]"
                end

                local diceKind = "d" .. tostring(data.sides)
                local firstMessage = header .. chatText(" — ") .. "[b][79C0FF]" .. shortBroadcastText(data.label, 42) .. "[-][/b]"
                local secondMessage = "[C9D1D9]Кубы: [-][FFDD55][b]" .. diceKind .. "[/b][-]"
                local thirdMessage = "[b][E6EDF3]Результат:[/b][-] " .. rollText
                broadcastRollPair(firstMessage, secondMessage, thirdMessage)
            end
        )
        return
    end

    -- Проверка характеристики или навыка через общий движок d100.
    local isCombat = (data.target_id == "tot_melee" or data.target_id == "tot_ranged")
    local function rollNow(callbackColor)
        performPercentileTest(data.label, data.target_id, callbackColor or player_color, {combat = isCombat})
    end

    if alt_click then
        showPercentileConditionDialog(player_color, rollNow, data.target_id, data.label)
    else
        rollNow(player_color)
    end
end





--=====================================================================
-- СОЗДАНИЕ ЭЛЕМЕНТОВ ИНТЕРФЕЙСА
--=====================================================================

-- Вычисляемые поля создаются как кнопки нулевого размера (видна только подпись), а не как
-- поля ввода, поэтому игрок физически не может их редактировать.
-- Пастельные цвета характеристик: фон полей «Старт/Продвижения», тёмный оттенок для цифры «Текущее».
IM_CHAR_COLORS = {
    ws = {0.96, 0.78, 0.74}, bs = {0.97, 0.84, 0.68}, str = {0.93, 0.74, 0.76},
    tgh = {0.80, 0.86, 0.68}, ag = {0.72, 0.90, 0.80}, int = {0.72, 0.84, 0.96},
    per = {0.70, 0.90, 0.90}, wil = {0.82, 0.77, 0.96}, fel = {0.97, 0.91, 0.66},
}

function charKeyOfFieldId(id)
    if type(id) ~= "string" then return nil end
    return id:match("^start_(%a+)$") or id:match("^adv_(%a+)$"), id:match("^cur_(%a+)$")
end

-- Ключ характеристики по id поля умения «adv_<умение>»: берётся материнская характеристика.
function getSkillParentCharKey(id)
    if type(id) ~= "string" then return nil end
    local skillKey = id:match("^adv_([%w_]+)$")
    local skill = skillKey ~= nil and IM_SKILL_BY_KEY[skillKey] or nil
    if skill == nil then return nil end
    return tostring(skill.characteristic_id):match("^cur_(%a+)$")
end

function getCharacteristicFieldColor(id)
    local specIndex = type(id) == "string" and tonumber(id:match("^spec_adv_(%d+)$")) or nil
    if specIndex ~= nil then return getSpecAdvFieldColor(specIndex) end
    local key = charKeyOfFieldId(id)
    if key ~= nil and IM_CHAR_COLORS[key] ~= nil then return IM_CHAR_COLORS[key] end
    local parent = getSkillParentCharKey(id)
    return parent ~= nil and IM_CHAR_COLORS[parent] or nil
end

-- Итоговые значения («Текущее», «Итого») остаются чёрными.
function getCharacteristicTextColor(id)
    return IMCorruption and IMCorruption.displayColors[id]
end

-- Цвет названия в чате: характеристика — свой цвет, умение — цвет материнской характеристики.
-- Цвет заголовка по ключу характеристики (hex).
function getCharacteristicHex(key)
    local color = key ~= nil and IM_CHAR_COLORS[key] or nil
    if color == nil then return nil end
    local function channel(v) return math.max(0, math.min(255, math.floor(v * 255 + 0.5))) end
    return string.format("%02X%02X%02X", channel(color[1]), channel(color[2]), channel(color[3]))
end

-- Заголовки со сложным названием (специализации) регистрируются явно перед броском.
IM_ROLL_TITLE_HEX = IM_ROLL_TITLE_HEX or {}

do
    local titles, folded = {}, nil
    for _, ch in ipairs(IM_CHARACTERISTICS) do
        titles[ch.label] = getCharacteristicHex(ch.key)
    end
    for _, skill in ipairs(IM_SKILL_TOTALS) do
        titles[skill.label] = getCharacteristicHex(skill.characteristic_id:sub(5))
    end
    function getRollTitleHex(label)
        if type(label) ~= "string" or label == "" then return nil end
        local hex = IM_ROLL_TITLE_HEX[label] or titles[label]
        if hex then return hex end
        local at = label:find(" (", 1, true)
        local base = at and label:sub(1, at-1) or label
        if titles[base] then return titles[base] end
        if #base > 64 or not IMTalent or not IMTalent.normalizeName then return nil end
        if not folded then
            folded = {}
            for name, color in pairs(titles) do folded[IMTalent.normalizeName(name)] = color end
        end
        return folded[IMTalent.normalizeName(base)]
    end
end

function createDisplay()
    for _, data in ipairs(SHEET_LAYOUT.display) do
        local value = displayValues[data.id]
        createRegisteredButton("display:" .. data.id, {
            click_function = "click_none",
            function_owner = self,
            label = tostring(value == nil and DERIVED_PLACEHOLDER or value),
            position = data.pos,
            scale = buttonScale,
            width = 0,
            height = 0,
            font_size = data.font_size or 200,
            color = buttonColor,
            font_color = getCharacteristicTextColor(data.id) or buttonFontColor,
            tooltip = data.tooltip or "Вычисляемое значение",
        })
    end
end

-- Пустой обработчик для кнопок-индикаторов, которые ничего не делают при нажатии.
function click_none()
end

-- Hover-подсказки для редактируемых полей. Явные tooltip из раскладки имеют приоритет;
-- для структурированных id добавляем понятное описание автоматически.
function getTextboxTooltip(data, value)
    if data.id and data.id:match("^mutations") then
        local name=tostring(value or sheetState.values[data.id] or "")
        local item=IMCorruption.find(name)
        return item and item.tip or (name:find("%S") and name or "Мутация или осквернение. Бросок к10 справа.")
    end
    if data.id and (data.id:match("^talent_name_%d+$") or data.id:match("^talent_effect_%d+$")) then
        local text = tostring(value or sheetState.values[data.id] or "")
        if text:find("[^ \t\r\n]") then return text end
    end
    if data.tooltip ~= nil and data.tooltip ~= "" then return data.tooltip end
    local id = tostring(data.id or "")
    if id:match("^start_") then
        return "Стартовое значение характеристики. Вводится вручную."
    elseif id:match("^adv_") then
        if findCharacteristicByFieldId(id) ~= nil then
            return "Улучшения характеристики: 1 улучшение = +1 (обычный предел 60)."
        end
        return "Улучшения умения: 1 улучшение = +5, не более 4 (стр. 91)."
    elseif id:match("^spec_adv_") then
        return "Улучшения специализации: 1 улучшение = +5 к итогу, не более 4 (стр. 92)."
    elseif id:match("^spec_name_") then
        return "Название специализации."
    end
    return data.label or "Редактируемое поле"
end

--=====================================================================
-- ТАЛАНТЫ: СПРАВОЧНИК И ИНФОРМАЦИОННЫЕ КНОПКИ
--=====================================================================
do -- Приватная область видимости IMTalent; не расширяем верхнеуровневый chunk.
local TALENT_PRIVATE = {}

-- Механика и полный текст принадлежат только Sheet 1. Вводимая выжимка
-- talent_effect_N — произвольная заметка строки и никогда не источник правил.
IMTalent.ROWS = 11
IMTalent.OFFSET = {-0.282, 0.004, 0} -- кнопка в промежутке между названием и эффектом
IMTalent.SIZE = {width = 190, height = 190, font_size = 150}
IMTalent.COLOR_HIDDEN = {1, 1, 1, 0}
IMTalent.SCALE_HIDDEN = {0, 0, 0}
IMTalent.shown = {}

local TALENT_AUTOMATION_MODES = {off=true, auto=true, ask=true}

function IMTalent.getAutomationMode()
    if IMMASTER_MODE == true then return "off" end
    local mode = type(sheetState) == "table" and sheetState.talentAutomationMode or nil
    return TALENT_AUTOMATION_MODES[mode] == true and mode or "ask"
end

function IMTalent.setAutomationMode(mode)
    if IMMASTER_MODE == true or type(sheetState) ~= "table" or TALENT_AUTOMATION_MODES[mode] ~= true then
        return false
    end
    if sheetState.talentAutomationMode == mode then return true end
    sheetState.talentAutomationMode = mode
    if type(updateSave) == "function" then updateSave() end
    return true
end

-- Каталог собирается из source/data/Talents_93.md инструментом
-- source/tools/import_talents_93.py; блок нельзя редактировать вручную.
-- BEGIN GENERATED IMTALENT DATABASE — DO NOT EDIT MANUALLY
IMTalent.DB = {
    ["talent_001"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет структурированного выбора чувства и маркера конкретного обнаружения; ведущий определяет применимость.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[Одно из ваших основных чувств развито лучше обычного, что позволяет вам замечать то, что пропустили бы другие. Вы можете предпринимать проверки Восприятия, чтобы заметить обычно незаметные вещи, если это связано с выбранным чувством, когда вам укажет ведущий. Например, вы можете заметить маленький сервочереп на огромном расстоянии, почуять почти не имеющий запаха яд, услышать дыхание сидящего в засаде бандита, прочесть печатный текст на ощупь или определить на вкус, что два пайка были выпущены на разных мануфакторумах.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_001]],
        manualEffects = {},
        name = [[ОБОСТРЁННЫЕ ЧУВСТВА]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 1,
        summary = [[Одно из ваших основных чувств развито лучше обычного, что позволяет вам замечать то, что пропустили бы другие. Вы можете предпринимать проверки Восприятия, чтобы заметить обычно незаметные вещи, если это связано с…]]
    },
    ["talent_002"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет обработчика получения критической раны, временного изменения скорости и точных маркеров погони/паники.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[Когда ваша жизнь в опасности, вы способны двигаться очень быстро. Если вы получаете критическую рану (см. стр. 214), ваша [i]скорость[/i] возрастает на шаг до конца сцены. Также вы получаете [i]преимущество[/i] в проверках [i]Атлетики[/i], предпринятых в ходе [i]погони[/i] (см. стр. 204) или [i]паники[/i] (см. стр. 208).]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_002]],
        manualEffects = {},
        name = [[ПРИЛИВ АДРЕНАЛИНА]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 2,
        summary = [[Когда ваша жизнь в опасности, вы способны двигаться очень быстро. Если вы получаете критическую рану (см. стр. 214), ваша скорость возрастает на шаг до конца сцены. Также вы получаете преимущество в проверках Атлетики,…]]
    },
    ["talent_003"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Расчёт урона и свойства оружия находятся в боевом контуре Листа 2; текущий контракт не передаёт этот режим в Лист 1.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] Ловкость 45, два улучшения [i]Боя[/i]

Вы полагаетесь не на силу, а на скорость и точность ударов. Вы можете использовать бонус Ловкости вместо бонуса Силы, когда подсчитываете урон от холодного оружия со свойством [i]Незаметное[/i].]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_003]],
        manualEffects = {},
        name = [[ПРОВОРНЫЕ УДАРЫ]],
        requirements = {
            {
                attribute = [[ag]],
                kind = [[attribute]],
                min = 45
            },
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[melee]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[Ловкость 45, два улучшения *Боя*]],
        sourceOrder = 3,
        summary = [[Вы полагаетесь не на силу, а на скорость и точность ударов. Вы можете использовать бонус Ловкости вместо бонуса Силы, когда подсчитываете урон от холодного оружия со свойством Незаметное.]]
    },
    ["talent_004"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Не ведётся история первой встречи с группой и отдельный срок действия влияния.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Командования[/i]

Вы излучаете уверенность и готовность повелевать, а одно ваше присутствие подавляет. Когда вы в первый раз сталкиваетесь с некой группой, вы можете предпринять [b]среднюю (+0) проверку[/b] [i]Взаимопонимания[/i] или [i]Командования[/i]. В случае успеха вы получаете +1 к [i]влиянию[/i] на эту группу до конца задания.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_004]],
        manualEffects = {},
        name = [[АУРА ВЛАСТИ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[presence]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Командования*]],
        sourceOrder = 4,
        summary = [[Вы излучаете уверенность и готовность повелевать, а одно ваше присутствие подавляет. Когда вы в первый раз сталкиваетесь с некой группой, вы можете предпринять среднюю (+0) проверку Взаимопонимания или Командования. В…]]
    },
    ["talent_005"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Состав двух оружий и происхождение штрафа формируются в боевом контуре; контекст броска недостаточен.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[Вы одинаково хорошо умеете действовать обеими руками и не получаете штрафа за применение неосновной руки. Также вы можете сражаться одноручным холодным оружием и пистолетом одновременно, не получая штрафа.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_005]],
        manualEffects = {},
        name = [[АМБИДЕКСТРИЯ]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 5,
        summary = [[Вы одинаково хорошо умеете действовать обеими руками и не получаете штрафа за применение неосновной руки. Также вы можете сражаться одноручным холодным оружием и пистолетом одновременно, не получая штрафа.]]
    },
    ["talent_006"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет единой транзакции изменения серьёзности критической раны с привязкой к источнику и числу улучшений.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Медики[/i]

Ваши познания в физиологии позволяют вам лучше разбираться в ранениях и их причинах. Обычно это помогает их лечить, но полезно и для того, чтобы таковые причинять. Когда вы наносите критическое попадание или критическую рану, вы можете увеличить серьёзность нанесённой раны на количество приобретённых улучшений [i]Медики[/i].]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_006]],
        manualEffects = {},
        name = [[ПРАКТИЧЕСКАЯ АНАТОМИЯ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[medicae]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Медики*]],
        sourceOrder = 6,
        summary = [[Ваши познания в физиологии позволяют вам лучше разбираться в ранениях и их причинах. Обычно это помогает их лечить, но полезно и для того, чтобы таковые причинять. Когда вы наносите критическое попадание или критическую…]]
    },
    ["talent_007"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Вариант таланта и цель проверки не хранятся в структурированных полях строки.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[У вас врождённая способность к искусствам. Этот талант можно приобретать несколько раз, всякий раз выбирая новый вариант:

• [b]Литератор:[/b] вы получаете +2 успеха на проверки, связанные с чтением или письмом – например, чтобы составить сборник исчерпывающих доказательств или понять, на какие саги ссылается хитро зашифрованное послание.

• [b]Живописец:[/b] вы получаете +2 успеха на проверки, связанные с рисованием – например, чтобы сделать набросок чьего-то лица, определить художника, что нарисовал фреску, или выявить подделку.

• [b]Музыкант:[/b] вы получаете +2 успеха на проверки, связанные с пением или музыкой – например, чтобы петь в хоре или определить, на какой планете родился человек, по мелодии, что он напевает себе под нос.

• [b]Актёр:[/b] вы получаете +2 успеха на проверки, связанные с актёрской игрой и театром – например, чтобы устроить драматичное представление или определить, что человек носит униформу, сшитую не для него.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_007]],
        manualEffects = {},
        name = [[ЧЕЛОВЕК ИСКУССТВА]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 7,
        summary = [[У вас врождённая способность к искусствам. Этот талант можно приобретать несколько раз, всякий раз выбирая новый вариант:]]
    },
    ["talent_008"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет сквозной связи действия Помощь с последующим броском другого персонажа.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[Вы готовы уверенно и толково помогать даже в том, в чём не разбираетесь. Вы можете использовать действие [i]Помощь[/i] (см. стр. 208), чтобы помочь кому-либо, даже если не имеете улучшений в нужном умении. Кроме того, имея улучшения и помогая другим, вы приносите товарищу +1 успех.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_008]],
        manualEffects = {},
        name = [[ЗАБОТЛИВЫЙ ПОМОЩНИК]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 8,
        summary = [[Вы готовы уверенно и толково помогать даже в том, в чём не разбираетесь. Вы можете использовать действие Помощь (см. стр. 208), чтобы помочь кому-либо, даже если не имеете улучшений в нужном умении. Кроме того, имея…]]
    },
    ["talent_009"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Много независимых событий и типов урона/состояний; текущий API броска не покрывает полный набор.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] этот талант можно взять только при создании персонажа. Вы не можете быть одновременно [i]Псайкером[/i] и [i]Пустым[/i].

Вы – психически пустой человек, один из крайне редких бездушных, наделённых геном парии, что отрезает вас от Варпа. Вы не отражаетесь в Имматериуме, отчего псайкеры и демоны боятся вас. Вы нарушаете доступ к Имматериуму для всех вокруг себя. Обычным людям вы кажетесь жутковатым, а долгое соседство с вами может вызвать головную боль или тошноту

Этот талант оказывает на персонажа следующее воздействие:

• Вы автоматически проходите все встречные проверки против психосил. Считается, что в этой проверке вы набрали +1 успех.

• Вас нельзя заметить одним только [i]Психическим чутьём[/i] (см. стр. 93).

• Вам не страшна одержимость демонами.

• Вы не получаете очки порчи.

• Все проверки Товарищества, что вы предпринимаете при общении с существами, имеющими связь с Варпом (то есть всеми не-пустыми), бросаются с [i]помехой[/i].

• Проверки, совершённые, чтобы сотворить психосилу, которая подействует в той зоне, где вы находитесь, или совершённые на [i]ближней[/i] дистанции от вас, бросаются с [i]помехой[/i].

• Для демонов зона, в которой вы находитесь, считается [i]слегка опасной[/i] (см. стр. 206).

• Существа с коллективным разумом (например, культисты генокрадов), что входят в одну зону с вами или начинают там свой ход, должны пройти [b]среднюю (+0) проверку Дисциплины (Самообладание)[/b] или будут [i]оглушены[/i] (см. стр. 356).

▎ [b]БРЕМЯ ПАРИИ[/b]

▎ Психическая пустота – серьёзное преимущество, но и ужасная стигма. Её стоит брать только хорошо подумав и обсудив с ведущим. Если в группе есть псайкер, стоит решить, как эти герои будут взаимодействовать. Хотя союз псайкера и пустого может оказаться мощным оружием против демонов, колдунов и других врагов Империума, неработающий психический дар – уже не дар, а проклятие.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_009]],
        manualEffects = {},
        name = [[ПУСТОЙ]],
        requirements = {
            {
                kind = [[manual_review]],
                reason = [[creation_only]],
                sourceText = [[Этот талант можно взять только при создании персонажа; источник не содержит отдельного состояния создания персонажа на листе.]]
            },
            {
                kind = [[incompatible_talent]],
                talentId = [[talent_074]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[этот талант можно взять только при создании персонажа. Вы не можете быть одновременно *Псайкером* и *Пустым*.]],
        sourceOrder = 9,
        summary = [[Вы – психически пустой человек, один из крайне редких бездушных, наделённых геном парии, что отрезает вас от Варпа. Вы не отражаетесь в Имматериуме, отчего псайкеры и демоны боятся вас. Вы нарушаете доступ к Имматериуму…]]
    },
    ["talent_010"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет диалога выбора зоны и безопасной транзакции изменения перелома цели.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения в одной специализации [i]Медики[/i]

Ваша медицинская подготовка позволяет находить изъяны в организме и пользоваться этим. Потратив [i]действие[/i], вы можете сломать кость [i]обездвиженному[/i] врагу, если с ним связана ваша специализация в [i]Медике[/i]. Выберите зону попадания. Теперь в ней есть [i]малый перелом[/i] (см. стр. 216). Если такой там уже был, он меняется на [i]серьёзный перелом[/i] (см. стр. 216).

[b]Пример:[/b] Клаудия имеет два улучшения в Медике (Альдары) и взяла в [i]захват[/i] (см. стр. 208) альдарского странника (см. стр. 347). Тратя [i]действие[/i], она применяет талант [i]Костолом[/i] на руку обездвиженного захватом альдара. Теперь у ксеноса есть [i]малый перелом[/i] этой руки, что вызывает [i]помеху[/i], когда он совершает ей какие-либо действия.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_010]],
        manualEffects = {},
        name = [[КОСТОЛОМ]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 2,
                skill = [[medicae]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения в одной специализации *Медики*]],
        sourceOrder = 10,
        summary = [[Ваша медицинская подготовка позволяет находить изъяны в организме и пользоваться этим. Потратив действие, вы можете сломать кость обездвиженному врагу, если с ним связана ваша специализация в Медике. Выберите зону…]]
    },
    ["talent_011"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет точного маркера оценки взятки и общей функции расчёта цены всех взяток.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Чутья (Люди)[/i]

Вы нутром чуете, кого можно подкупить и как манипулировать людьми с помощью денежных подарков. Вы получаете [i]преимущество[/i] в проверках [i]Чутья (Люди)[/i], предпринятых, чтобы понять, примет человек взятку или нет. Также сумма всех взяток для вас понижается на 10% за каждое улучшение [i]Взаимопонимания (Торг)[/i].]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_011]],
        manualEffects = {},
        name = [[ПОДКУП]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Люди]],
                skill = [[intuition]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Чутья (Люди)*]],
        sourceOrder = 11,
        summary = [[Вы нутром чуете, кого можно подкупить и как манипулировать людьми с помощью денежных подарков. Вы получаете преимущество в проверках Чутья (Люди), предпринятых, чтобы понять, примет человек взятку или нет. Также сумма…]]
    },
    ["talent_012"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нужны выбор защищаемой цели/зоны и изменение распределения атак в боевом потоке.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] три улучшения [i]Рефлексов[/i]

Со щитом в руках вам нет равных. Используя щит и применяя действие [i]Защита[/i], вы можете защитить ещё одного соратника в [i]непосредственной близости[/i] или защитить и соратника в [i]непосредственной близости[/i], и зону, в которой вы находитесь.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_012]],
        manualEffects = {},
        name = [[ЩИТОНОСЕЦ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 3,
                skill = [[reflexes]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[три улучшения *Рефлексов*]],
        sourceOrder = 12,
        summary = [[Со щитом в руках вам нет равных. Используя щит и применяя действие Защита, вы можете защитить ещё одного соратника в непосредственной близости или защитить и соратника в непосредственной близости, и зону, в которой вы…]]
    },
    ["talent_013"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Общее поле skill не определяет цель проверки; взлом/проникновение нужно явно маркировать.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] по одному улучшению в [i]Атлетике[/i] и [i]Скрытности[/i]

Взлом и проникновение – обычное дело для вас. Вы получаете [i]преимущество[/i] в проверках, связанных с попытками взлома и проникновения – например, когда залезаете на здание, тихо выбиваете стекло, взламываете двери или сейфы.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_013]],
        manualEffects = {},
        name = [[ВЗЛОМЩИК]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 1,
                skill = [[athletics]]
            },
            {
                kind = [[skill_advancement]],
                min = 1,
                skill = [[stealth]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[по одному улучшению в *Атлетике* и *Скрытности*]],
        sourceOrder = 13,
        summary = [[Взлом и проникновение – обычное дело для вас. Вы получаете преимущество в проверках, связанных с попытками взлома и проникновения – например, когда залезаете на здание, тихо выбиваете стекло, взламываете двери или сейфы.]]
    },
    ["talent_014"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Не каждый тест Медики в бою лечит критическую рану; отсутствует точный вид медицинского действия.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Медики[/i]

Имея инструменты хирургеона (см. стр. 145), вы можете проводить операции. Также вы способны делать ампутации (см. стр. 217) и лечить критические раны, что за пределами возможностей других персонажей. Также вы получаете [i]преимущество[/i] в проверках, когда лечите критические раны в бою.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_014]],
        manualEffects = {},
        name = [[ХИРУРГЕОН]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[medicae]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Медики*]],
        sourceOrder = 14,
        summary = [[Имея инструменты хирургеона (см. стр. 145), вы можете проводить операции. Также вы способны делать ампутации (см. стр. 217) и лечить критические раны, что за пределами возможностей других персонажей. Также вы получаете…]]
    },
    ["talent_015"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Итоговая помеха не сохраняет источник; удаление общей помехи могло бы отменить другие причины.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] по два улучшения [i]Дисциплины[/i] и [i]Стрельбы[/i]

Бесконечные часы практики, подготовки и муштры научили вас концентрировать огонь своего оружия, даже когда враг всего в шаге от вас. Вы не получаете [i]помех[/i] на стрелковые атаки, вызванные противником в [i]непосредственной близости[/i].]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_015]],
        manualEffects = {},
        name = [[ОГНЕВАЯ ДИСЦИПЛИНА]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[discipline]]
            },
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[ranged]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[по два улучшения *Дисциплины* и *Стрельбы*]],
        sourceOrder = 15,
        summary = [[Бесконечные часы практики, подготовки и муштры научили вас концентрировать огонь своего оружия, даже когда враг всего в шаге от вас. Вы не получаете помех на стрелковые атаки, вызванные противником в непосредственной…]]
    },
    ["talent_016"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет безопасного вклада таланта в общий расчёт численного превосходства отряда.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Боя[/i]

Годы боевого опыта позволяют вам справляться с менее умелыми врагами. Этот талант можно приобретать несколько раз. При расчёте [i]численного превосходства[/i] в бою вы считаетесь не одним человеком, а двумя.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_016]],
        manualEffects = {},
        name = [[МАСТЕР РУКОПАШНОЙ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[melee]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Боя*]],
        sourceOrder = 16,
        summary = [[Годы боевого опыта позволяют вам справляться с менее умелыми врагами. Этот талант можно приобретать несколько раз. При расчёте численного превосходства в бою вы считаетесь не одним человеком, а двумя.]]
    },
    ["talent_017"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет результата события Отвержения ведьмовства с целью и варп-уровнем силы.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] Сила воли 40, талант [i]Псайкер[/i]

Вам недостаточно просто отрезать псайкера от сил Варпа. Вы умеете искажать его силу, перенаправлять её в его же разум, карая нечестивца за преступное колдовство и непростительное богохульство.

Когда вы успешно применяете [i]отвержение ведьмовства[/i] (см. стр. 163), чтобы не дать псайкеру сотворить психосилу, этот псайкер получает количество ран, равное варп-уровню психосилы, которую он пытался творить.

▎ [b]ЭГИДА ИМПЕРАТОРА[/b]

▎ С разрешения ведущего, этот талант могут приобретать персонажи, не имеющие таланта [i]Псайкер[/i] – подразумевается, что защиту им дарует не собственный дар, а врождённая способность к сопротивлению психосилам, природа которой неясна даже псайкерам. Вы можете приписать это своей непоколебимой вере (обычно в Императора) или защите иных, менее благих сил. Как бы то ни было, вы чувствуете отвращение к психосилам и можете применять действие [i]Отвергни ведьмовство[/i], используя ваше умение [i]Дисциплина (Психосилы)[/i].]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_017]],
        manualEffects = {},
        name = [[СМЕРТЬ ВЕДЬМЕ!]],
        requirements = {
            {
                attribute = [[wil]],
                kind = [[attribute]],
                min = 40
            },
            {
                kind = [[talent]],
                talentId = [[talent_074]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[Сила воли 40, талант *Псайкер*]],
        sourceOrder = 17,
        summary = [[Вам недостаточно просто отрезать псайкера от сил Варпа. Вы умеете искажать его силу, перенаправлять её в его же разум, карая нечестивца за преступное колдовство и непростительное богохульство.]]
    },
    ["talent_018"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет достоверного различения получения/сопротивления конкретному состоянию и захвату во всех инициаторах проверок.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[Вы удивительно гибкий, что позволяет вам избавляться от оков или протискиваться в узкие проходы. Вы можете пролезть в очень маленькое или тесное для человека место, вроде некоторых труб на мануфакторуме. Кроме того, вы получаете [i]преимущество[/i] на проверки, предпринятые, чтобы сопротивляться состоянию [i]Обездвиживание[/i] или его получению, а также [i]захвату[/i] (см. стр. 208).]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_018]],
        manualEffects = {},
        name = [[ЧЕЛОВЕК-ЗМЕЯ]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 18,
        summary = [[Вы удивительно гибкий, что позволяет вам избавляться от оков или протискиваться в узкие проходы. Вы можете пролезть в очень маленькое или тесное для человека место, вроде некоторых труб на мануфакторуме. Кроме того, вы…]]
    },
    ["talent_019"] = {
        aliases = {},
        automationNote = [[Эффект остаётся ручным: хотя исход встречной защиты известен, нет безопасного обратного маршрута обычного урона защитника первоначальному атакующему (включая внешний лист) и per-round учёта числа покупок таланта.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] три улучшения [i]Боя[/i]

Вы знаете, что «лучшая защита – это нападение» и привыкли отвечать на вражеские удары молниеносными контратаками.

Если враг предпринимает против вас атаку в ближнем бою, но во встречной проверке [i]Боя[/i] побеждаете вы (см. стр. 211), вы можете нанести противнику урон, как если бы атаковали сами. Этот талант можно приобретать несколько раз.

За один раунд можно нанести столько контратак, сколько раз вы приобрели этот талант.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_019]],
        manualEffects = {},
        name = [[КОНТРАТАКА]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 3,
                skill = [[melee]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[три улучшения *Боя*]],
        sourceOrder = 19,
        summary = [[Вы знаете, что «лучшая защита – это нападение» и привыкли отвечать на вражеские удары молниеносными контратаками.]]
    },
    ["talent_020"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет управляющего API, который может выдать ход и зарезервировать пропуск следующего раунда.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] 3 улучшения [i]Рефлексов[/i]

Вы знаете, как нанести сокрушительный удар врагу, над которым имеете преимущество. Если у вас есть 2 или более очка [i]превосходства[/i], вы можете предпринять два хода подряд прямо сейчас, отказавшись от своего хода в следующем раунде.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_020]],
        manualEffects = {},
        name = [[ПОСЛЕДНИЙ УДАР]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 3,
                skill = [[reflexes]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[3 улучшения *Рефлексов*]],
        sourceOrder = 20,
        summary = [[Вы знаете, как нанести сокрушительный удар врагу, над которым имеете преимущество. Если у вас есть 2 или более очка превосходства, вы можете предпринять два хода подряд прямо сейчас, отказавшись от своего хода в…]]
    },
    ["talent_021"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Проверка Логики (Следствие) сама по себе не доказывает, что действие — поиск в архиве или атрибуция источника.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Логики (Следствие)[/i]

Вы от природы хорошо умеете работать с потоками данных и без труда ориентируетесь в запутанных имперских архивах. Вы получаете [i]преимущество[/i] в проверках, призванных найти сведения в документе или извлечь их из архива (неважно, бумажного или цифрового). Кроме того, вы читаете вдвое быстрее обычного.

Если вы ещё раз приобретёте этот талант, то будете получать [i]преимущество[/i] на все проверки, предпринятые, чтобы определить, где, кем, как и когда была создана изучаемая информация.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_021]],
        manualEffects = {},
        name = [[ИНФОАРХЕОЛОГ]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Следствие]],
                skill = [[logic]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Логики (Следствие)*]],
        sourceOrder = 21,
        summary = [[Вы от природы хорошо умеете работать с потоками данных и без труда ориентируетесь в запутанных имперских архивах. Вы получаете преимущество в проверках, призванных найти сведения в документе или извлечь их из архива…]]
    },
    ["talent_022"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Контекст сообщает стрелковую/точечную атаку, но не подтверждённое состояние Прицеливания и число покупок таланта.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] одно улучшение [i]Стрельбы[/i]

Когда у вас находится возможность как следует прицелиться, долгие тренировки оправдывают себя.

Совершая [i]Прицеливание[/i] (см. стр. 207) и стрелковую атаку, вы получаете +1 успех. Если вы приобретёте этот талант ещё раз, вы будете получать [i]преимущество[/i] при [i]точечных атаках[/i].]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_022]],
        manualEffects = {},
        name = [[ОРЛИНЫЙ ГЛАЗ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 1,
                skill = [[ranged]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[одно улучшение *Стрельбы*]],
        sourceOrder = 22,
        summary = [[Когда у вас находится возможность как следует прицелиться, долгие тренировки оправдывают себя.]]
    },
    ["talent_023"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нужен выбор результата и связь с соответствующей экономической операцией.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] по одному улучшению [i]Чутья (Люди)[/i] и [i]Взаимопонимания (Торг)[/i]

Вы умеете торговаться и заключать сделки. В ходе переговоров вы можете предпринять проверку [i]Чутья (Люди)[/i]. В случае успеха выберите одно из преимуществ:

• Вы узнаёте, что ваш визави готов принять в качестве взятки – подарок, сведения или соляры. Помните, что не каждого можно подкупить.

• Вы понижаете стоимость того, что покупаете, на 10%.

• Вы повышаете стоимость того, что продаёте, на 10%.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_023]],
        manualEffects = {},
        name = [[ДЕЛЕЦ]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 1,
                name = [[Люди]],
                skill = [[intuition]]
            },
            {
                kind = [[specialization_advancement]],
                min = 1,
                name = [[Торг]],
                skill = [[rapport]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[по одному улучшению *Чутья (Люди)* и *Взаимопонимания (Торг)*]],
        sourceOrder = 23,
        summary = [[Вы умеете торговаться и заключать сделки. В ходе переговоров вы можете предпринять проверку Чутья (Люди). В случае успеха выберите одно из преимуществ:]]
    },
    ["talent_024"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Отложенный взрыв, исключение цели и свойство оружия обрабатываются разными ветками Листа 2.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Стрельбы (Тяжёлое оружие)[/i] или два улучшения [i]Ловкости рук (Разминирование)[/i]

Взрывчатка – это ваша епархия, и вы доказали, что умеете с ней обращаться без вреда для себя. Потратив час, вы можете предпринять [b]проверку Техники (0+) (Инженерное дело)[/b], чтобы снять свойство [i]Непредсказуемое[/i] со взрывчатки. Сложность задаёт ведущий. Кроме того, готовя отложенный взрыв (см. стр. 134), вы можете увеличить урон от своей взрывчатки на величину своего бонуса Интеллекта.

Если вы приобретёте этот талант ещё раз, то используя оружие со свойством [i]Взрыв[/i], сможете применять его так, чтобы не нанести урона одному персонажу, которого иначе бы точно задело.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_024]],
        manualEffects = {},
        name = [[САПЁР]],
        requirements = {
            {
                kind = [[any_of]],
                options = {
                    {
                        kind = [[specialization_advancement]],
                        min = 2,
                        name = [[Тяжёлое оружие]],
                        skill = [[ranged]]
                    },
                    {
                        kind = [[specialization_advancement]],
                        min = 2,
                        name = [[Разминирование]],
                        skill = [[dexterity]]
                    }
                }
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Стрельбы (Тяжёлое оружие)* или два улучшения *Ловкости рук (Разминирование)*]],
        sourceOrder = 24,
        summary = [[Взрывчатка – это ваша епархия, и вы доказали, что умеете с ней обращаться без вреда для себя. Потратив час, вы можете предпринять проверку Техники (0+) (Инженерное дело), чтобы снять свойство Непредсказуемое со…]]
    },
    ["talent_025"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Выбор занятия и классификация свободно описанных задач не передаются в контекст броска.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[Вам особенно хорошо даётся какое-то занятие из [b]таблицы занятий честных тружеников[/b]. Выберите одно. Вы получаете [i]преимущество[/i] в связанных с ним проверках.

## ТАБЛИЦА ЗАНЯТИЙ ЧЕСТНЫХ ТРУЖЕНИКОВ

[b]Занятие:[/b] Фермер — [b]Описание:[/b] Вы умелый земледелец, рыбак, гроксопас или иным цивилизованным образом умеете добывать пропитание. — [b]Проверки:[/b] Вы получаете [i]преимущество[/i] в проверках, связанных с производством еды и знаниях о ней – например, при определении, что за мясо подают аристократу за ужином.
[b]Занятие:[/b] Уборщик — [b]Описание:[/b] Вы умелый чистильщик, уборщик и смотритель. — [b]Проверки:[/b] Вы получаете [i]преимущество[/i] в проверках, связанных с вашей работой – например, чтобы понять, как отмыть место преступления от улик.
[b]Занятие:[/b] Артист — [b]Описание:[/b] Вы одарённый певец или актёр, умеющий развлечь гостей или вышестоящих. — [b]Проверки:[/b] Вы получаете [i]преимущество[/i] в проверках, связанных с попытками устроить представление или узнать стиль другого исполнителя или его наставника.
[b]Занятие:[/b] Охотник — [b]Описание:[/b] Вы одарённый охотник, прекрасно умеющий добывать дичь вдали от цивилизации. Выберите места, охотиться в которых вам привычнее всего – леса, пустоши или подулей. — [b]Проверки:[/b] Вы получаете [i]преимущество[/i] в проверках, связанных с установкой ловушек или распознаванием зверей. Также вы можете обеспечивать едой количество человек, равное вашему бонусу Восприятия, если действуете в знакомой местности.
[b]Занятие:[/b] Портной — [b]Описание:[/b] Вы одарённый портной или модистка, привыкший шить одежду и униформу, что обозначает положение своих хозяев в Империуме. — [b]Проверки:[/b] Вы получаете [i]преимущество[/i] в проверках, связанных с одеждой – например, понять, какая на офицере форма: с чужого плеча или сшитая на заказ, или заметить, что человек носит костюм, подогнанный явно не под него.
[b]Занятие:[/b] Мануфакторный рабочий — [b]Описание:[/b] Вы умелый рабочий, привыкший к заводам и конвейерам. — [b]Проверки:[/b] Вы получаете [i]преимущество[/i] в проверках, связанных с работой мануфакторума, сменами, фиксацией выработки и иными подобными вопросами.
[b]Занятие:[/b] Каменщик — [b]Описание:[/b] Вы одарённый архитектор или строитель, знакомый с традиционными имперскими стилями зодчества. — [b]Проверки:[/b] Вы получаете [i]преимущество[/i] в проверках, связанных с чтением чертежей, поиском тайных комнат и оценкой устойчивости зданий.
[b]Занятие:[/b] Повар — [b]Описание:[/b] Вы умеете превращать почти несъедобные продукты в питательные и вкусные блюда. — [b]Проверки:[/b] Вы получаете [i]преимущество[/i] в проверках, связанных с приготовлением еды – например, чтобы сделать ужин товарищам или распознать в блюде яд.]],
        detachedBlocks = {
            [[ЧЕСТНЫЙ ТРУЖЕНИК: таблица занятий]]
        },
        effects = {},
        id = [[talent_025]],
        manualEffects = {},
        name = [[ЧЕСТНЫЙ ТРУЖЕНИК]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 25,
        summary = [[Вам особенно хорошо даётся какое-то занятие из таблицы занятий честных тружеников. Выберите одно. Вы получаете преимущество в связанных с ним проверках.]]
    },
    ["talent_026"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Контекст знает pointAttack, но не разделяет помеху от точечной атаки и прочие независимые помехи.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] три улучшения [i]Боя[/i]

В ближнем бою вы умеете наносить точные удары в те места, где они нанесут больше всего урона. Вы не получаете [i]помеху[/i], когда применяете [i]точечную атаку[/i] при помощи холодного оружия.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_026]],
        manualEffects = {},
        name = [[ТОЧНЫЕ УДАРЫ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 3,
                skill = [[melee]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[три улучшения *Боя*]],
        sourceOrder = 26,
        summary = [[В ближнем бою вы умеете наносить точные удары в те места, где они нанесут больше всего урона. Вы не получаете помеху, когда применяете точечную атаку при помощи холодного оружия.]]
    },
    ["talent_027"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нужен хук успешного нанесения урона, выбор состояния и применение состояния к цели.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Боя (Кулачного боя)[/i]

Вы в совершенстве освоили грязные приёмы. Нанося урон атакой в ближнем бою, вы можете причинить врагу состояние [i]Слепота[/i] или [i]Глухота[/i]. Если вы наберёте три успеха или больше, то вместо этого сможете причинить состояние [i]Оглушение[/i] (см. стр. 357).]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_027]],
        manualEffects = {},
        name = [[ГРЯЗНЫЙ БОЙ]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Кулачного боя]],
                skill = [[melee]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Боя (Кулачного боя)*]],
        sourceOrder = 27,
        summary = [[Вы в совершенстве освоили грязные приёмы. Нанося урон атакой в ближнем бою, вы можете причинить врагу состояние Слепота или Глухота. Если вы наберёте три успеха или больше, то вместо этого сможете причинить состояние…]]
    },
    ["talent_028"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нужны отдельная ветка атаки, проверка размера и атомарное изменение предмета/инвентаря.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Боя[/i]

Вы умеете разоружать врагов точным ударом по кисти или выверенным захватом запястья. Предпринимая атаку в ближнем бою против врага, что обладает тем же или меньшим [i]размером[/i], вы можете не наносить урон, а попытаться разоружить его. В случае успеха атаки противник роняет то, что держит в руках, и оно улетает в случайную соседнюю зону (подробности и последствия – на усмотрение ведущего). Если вы набрали два успеха, вы можете выбрать, в какую зону полетит оружие врага; если вы набрали четыре успеха, вы сами можете взять этот предмет выхватив его у врага прямо в воздухе (если у вас есть свободная рука).]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_028]],
        manualEffects = {},
        name = [[РАЗОРУЖЕНИЕ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[melee]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Боя*]],
        sourceOrder = 28,
        summary = [[Вы умеете разоружать врагов точным ударом по кисти или выверенным захватом запястья. Предпринимая атаку в ближнем бою против врага, что обладает тем же или меньшим размером, вы можете не наносить урон, а попытаться…]]
    },
    ["talent_029"] = {
        aliases = {},
        automationNote = [[Автоматизирована только ветка +2 успеха для Командования (Допрос/Запугивание). Штраф −2 к Товариществу против тех, кого пугает голос, по решению ведущего остаётся ручным.]],
        automationStatus = [[partial]],
        conditions = {},
        description = [[У вас пугающий и даже жутковатый голос. Вы получаете два успеха к проверкам [i]Командования (Допрос)[/i] и [i]Командования (Запугивание)[/i], когда говорите. Вы получаете -2 успеха в проверках Товарищества с теми, кого пугает ваш голос (по решению ведущего).]],
        detachedBlocks = {},
        effects = {
            {
                conditions = {
                    {
                        equals = [[presence]],
                        field = [[skill]]
                    },
                    {
                        field = [[specialization]],
                        oneOf = {
                            [[Допрос]],
                            [[Запугивание]]
                        }
                    }
                },
                kind = [[sl_adjustment]],
                stacking = [[sum]],
                value = 2
            }
        },
        id = [[talent_029]],
        manualEffects = {
            [[−2 успеха в проверках Товарищества с теми, кого пугает голос; применимость определяет ведущий.]]
        },
        name = [[ПУГАЮЩИЙ ГОЛОС]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 29,
        summary = [[У вас пугающий и даже жутковатый голос. Вы получаете два успеха к проверкам Командования (Допрос) и Командования (Запугивание), когда говорите. Вы получаете -2 успеха в проверках Товарищества с теми, кого пугает ваш…]]
    },
    ["talent_030"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет очереди перехвата чужих проверок, счётчика сцены и выбора варианта таланта.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[Каков бы ни был ваш нрав, вы точно знаете, как раздражать людей и отвлекать их внимание колкими и оскорбительными выпадами.

Вы можете использовать этот талант раз за сцену, чтобы вклиниться в проверку, которую предпринимает другой человек, и навязать ему [i]помеху[/i]. В бою этот талант используется в качестве реакции (см. стр. 199).

Приобретая этот талант второй раз, вы можете выбрать:

• [b]Центр внимания:[/b] находясь в [i]непосредственной близости[/i] от человека, что не является вашим соратником, вы можете навязать [i]помеху[/i] на проверки, что он предпринимает по отношению к кому угодно, кроме вас.

• [b]Наглое вмешательство:[/b] один раз за сцену вы можете использовать этот талант, чтобы цель также получила состояние [i]Оглушение (Малое)[/i] до конца своего следующего хода.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_030]],
        manualEffects = {},
        name = [[БЕСЦЕРЕМОННЫЙ]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 30,
        summary = [[Каков бы ни был ваш нрав, вы точно знаете, как раздражать людей и отвлекать их внимание колкими и оскорбительными выпадами.]]
    },
    ["talent_031"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет доверенного состава союзников и событий смены порядка ходов/проверки страха для группы.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] одно улучшение [i]Дисциплины[/i]

Вас учили встречаться в бою с бесчисленными ужасами вселенной в составе подготовленного отряда. Вы получаете [i]преимущество[/i] к проверкам, предпринятым, чтобы сопротивляться состоянию [i]Страх[/i], а также +1 успех к проверкам [i]Дисциплины[/i] за каждого соратника, обладающего талантом [i]Боевое слаживание[/i] и находящегося в этой же зоне.

Если в вашей группе есть второй обладатель таланта [i]Боевое слаживание[/i], вы оба можете приобрести его ещё раз, чтобы получить следующее преимущество:

• [b]Истребительная команда:[/b] всякий раз, когда вы находитесь в одной зоне с другим членом вашей команды, что имеет талант [i]Боевое слаживание[/i], вы можете (но не обязаны) действовать сразу после него. При этом вы получите +1 успех ко всем проверкам.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_031]],
        manualEffects = {},
        name = [[БОЕВОЕ СЛАЖИВАНИЕ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 1,
                skill = [[discipline]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[одно улучшение *Дисциплины*]],
        sourceOrder = 31,
        summary = [[Вас учили встречаться в бою с бесчисленными ужасами вселенной в составе подготовленного отряда. Вы получаете преимущество к проверкам, предпринятым, чтобы сопротивляться состоянию Страх, а также +1 успех к проверкам…]]
    },
    ["talent_032"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Бросок не содержит подтверждённую пару оружия и источник штрафа за бой двумя руками.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] талант [i]Амбидекстрия[/i], два улучшения [i]Боя (Одноручное оружие)[/i]

Вы наловчились сражаться двумя клинками не хуже, чем одним. Вы не страдаете от [i]помехи[/i], когда атакуете двумя единицами холодного оружия одновременно. Правила на [b]бой двумя руками[/b] см. на стр. 214.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_032]],
        manualEffects = {},
        name = [[ПАРНЫЕ КЛИНКИ]],
        requirements = {
            {
                kind = [[talent]],
                talentId = [[talent_005]]
            },
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Одноручное оружие]],
                skill = [[melee]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[талант *Амбидекстрия*, два улучшения *Боя (Одноручное оружие)*]],
        sourceOrder = 32,
        summary = [[Вы наловчились сражаться двумя клинками не хуже, чем одним. Вы не страдаете от помехи, когда атакуете двумя единицами холодного оружия одновременно. Правила на бой двумя руками см. на стр. 214.]]
    },
    ["talent_033"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нужны профиль оружия и отдельный боевой поток выбора варианта действия.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Боя (Одноручное оружие)[/i]

Вам нет равных, когда вы сталкиваетесь с врагом один на один с клинком в руке. Все одноручное холодное оружие, что не имеет свойства [i]Незаметное[/i], для вас имеет свойство [i]Оборонительное[/i].

Этот талант можно приобрести несколько раз. Всякий раз после первого выбирайте один пункт:

• [b]Финт:[/b] успешно атаковав одноручным холодным оружием, вы можете не наносить урон, а навязать врагу [i]помеху[/i] на его атаки против вас до конца вашего следующего хода.

• [b]Защита:[/b] совершая атаку одноручным холодным оружием, вы можете решить провести эту атаку с [i]помехой[/i], чтобы одновременно совершить действие [i]Уклонение[/i].]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_033]],
        manualEffects = {},
        name = [[ДУЭЛЯНТ]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Одноручное оружие]],
                skill = [[melee]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Боя (Одноручное оружие)*]],
        sourceOrder = 33,
        summary = [[Вам нет равных, когда вы сталкиваетесь с врагом один на один с клинком в руке. Все одноручное холодное оружие, что не имеет свойства Незаметное, для вас имеет свойство Оборонительное.]]
    },
    ["talent_034"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Это нарративное правило без броска или хранимой истории наблюдений.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[Вы с удивительной чёткостью и достоверностью помните всё, что видели. Даже если вы заметили что-то краем глаза, вы сможете вспомнить это идеально точно. Никакие проверки не требуются.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_034]],
        manualEffects = {},
        name = [[ИДЕАЛЬНАЯ ПАМЯТЬ]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 34,
        summary = [[Вы с удивительной чёткостью и достоверностью помните всё, что видели. Даже если вы заметили что-то краем глаза, вы сможете вспомнить это идеально точно. Никакие проверки не требуются.]]
    },
    ["talent_035"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет маркера поиска скрытого врага и отдельного управляемого ведущим тайного броска/контекста сна.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Бдительности[/i]

Ваши чувства всегда настороже и выискивают врагов Императора – возможно, вы даже спите с одним открытым глазом. Вы получаете +1 успех к проверкам, связанным с поиском незримых врагов, а также не получаете штрафов за состояния [i]Без сознания[/i] и [i]Слепота[/i], когда спите.

Кроме того, когда вы покидаете место, где осталась незамеченная вами улика или нечто интересное, ведущий может тайно бросить за вас проверку [i]Бдительности[/i], сам задав сложность. В случае успеха ведущий может сообщить вам об этой улике.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_035]],
        manualEffects = {},
        name = [[ВСЕГДА НАЧЕКУ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[awareness]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Бдительности*]],
        sourceOrder = 35,
        summary = [[Ваши чувства всегда настороже и выискивают врагов Императора – возможно, вы даже спите с одним открытым глазом. Вы получаете +1 успех к проверкам, связанным с поиском незримых врагов, а также не получаете штрафов за…]]
    },
    ["talent_036"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Не хранится фаза подготовки и не перехватывается первая успешная атака после неё.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Чутья (Люди)[/i]

Вы без сомнений будете использовать против своих врагов всё, что о них знаете. Если вы потратите время на этап [b]«Знай своего врага»[/b] (см. стр. 196), то сможете выбрать зону попадания вашей первой успешной атаки.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_036]],
        manualEffects = {},
        name = [[БОЛЕВЫЕ ТОЧКИ]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Люди]],
                skill = [[intuition]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Чутья (Люди)*]],
        sourceOrder = 36,
        summary = [[Вы без сомнений будете использовать против своих врагов всё, что о них знаете. Если вы потратите время на этап «Знай своего врага» (см. стр. 196), то сможете выбрать зону попадания вашей первой успешной атаки.]]
    },
    ["talent_037"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Талант требует выбранной специализации и контекста управления конкретной техникой; текущий бросок этих данных не содержит.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] три улучшения [i]Пилотирования[/i] в определённой специализации.

Вы способны воспринимать свою машину, танк или самолёт как продолжение собственного тела. Сидя за рулём или штурвалом техники, соответствующей выбранной вами специализации, вы всегда осознаёте её размер и положение относительно окружения. Вы всегда знаете, где она сможет протиснуться, и быстро поймёте, если какой-то узел выйдет из строя (например, можете почувствовать сбой ауспика или осознать, что диверсант повредил излучатель пустотных щитов). Кроме того, вы не получаете [i]помех[/i], вызванных состоянием [i]Слепота[/i], когда предпринимаете проверку [i]Пилотирования[/i], связанную с той же специализацией, что и этот талант, а при управлении единицей техники, где требуется несколько членов экипажа, считаетесь за двоих.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_037]],
        manualEffects = {},
        name = [[СВЯЗЬ С МАШИНОЙ]],
        requirements = {
            {
                kind = [[manual_review]],
                reason = [[specialization_unspecified]],
                sourceText = [[Три улучшения Пилотирования в определённой специализации; название специализации в источнике не указано.]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[три улучшения *Пилотирования* в определённой специализации.]],
        sourceOrder = 37,
        summary = [[Вы способны воспринимать свою машину, танк или самолёт как продолжение собственного тела. Сидя за рулём или штурвалом техники, соответствующей выбранной вами специализации, вы всегда осознаёте её размер и положение…]]
    },
    ["talent_038"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет счётчика использования на игровую встречу и проверки сюжетной связи с верой/противником.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] вы должны принадлежать к Адептус Министорум или иметь +2 [i]влияния[/i] на Адептус Министорум и два улучшения [i]Знаний (Богословие)[/i].

Вы – истинно верующий член Имперского культа, преданный и набожный прихожанин государственной церкви Империума и слуга Бога-Императора. Ваша вера – луч света во тьме сорок первого тысячелетия. Вы можете положиться на неё, чтобы исполнять Его божественную волю, но, употребив её во зло, вы навлечёте на себя кару за отступничество.

Один раз за игровую встречу вы можете увеличить количество успехов в проверке, связанной с вашей верой, на величину своего бонуса Силы воли.

• Если вы допрашиваете подозреваемого в ереси, вы можете пригрозить ему огненным правосудием Бога-Императора и получить бонусные успехи в проверке [i]Командования (Запугивание)[/i].

• Если вы в праведном гневе сражаете мерзкого ксеноса или еретика, вы можете прокричать яростное благословение Императора и получить бонусные успехи к своей следующей атаке.

• Если вы пытаетесь вспомнить что-либо или найти нужный священный текст, вы можете взмолиться Императору о наставлении и получить бонусные успехи к проверке [i]Знаний (Богословие)[/i].]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_038]],
        manualEffects = {},
        name = [[НАБОЖНОСТЬ (ИМПЕРСКИЙ КУЛЬТ)]],
        requirements = {
            {
                kind = [[manual_review]],
                reason = [[faction_or_influence]],
                sourceText = [[Принадлежность к Адептус Министорум или +2 влияния на Адептус Министорум; соответствующие данные персонажа не представлены в проверяемых полях листа.]]
            },
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Богословие]],
                skill = [[lore]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[вы должны принадлежать к Адептус Министорум или иметь +2 *влияния* на Адептус Министорум и два улучшения *Знаний (Богословие)*.]],
        sourceOrder = 38,
        summary = [[Вы – истинно верующий член Имперского культа, преданный и набожный прихожанин государственной церкви Империума и слуга Бога-Императора. Ваша вера – луч света во тьме сорок первого тысячелетия. Вы можете положиться на…]]
    },
    ["talent_039"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет безопасного API удаления/возврата персонажа в сцену с отложенным действием.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] три улучшения [i]Взаимопонимания (Обман)[/i]

Вы знаете, как использовать хаос боя, чтобы запутать врагов, изображая трусость. Потратив [i]действие[/i], вы можете сделать вид, что впали в [i]панику[/i] (см. стр. 208). Уменьшите [i]превосходство[/i] на 1 и удалите персонажа из сцены. В начале своего следующего хода вы можете выбрать любую точку в пределах [i]дальней[/i] дистанции от той, где находились до ложного отступления. Теперь вы находитесь там, скрытым от врагов. Когда (и если) вы вернётесь в бой, ваше [i]превосходство[/i] поднимется на 1.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_039]],
        manualEffects = {},
        name = [[ЛОЖНОЕ ОТСТУПЛЕНИЕ]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 3,
                name = [[Обман]],
                skill = [[rapport]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[три улучшения *Взаимопонимания (Обман)*]],
        sourceOrder = 39,
        summary = [[Вы знаете, как использовать хаос боя, чтобы запутать врагов, изображая трусость. Потратив действие, вы можете сделать вид, что впали в панику (см. стр. 208). Уменьшите превосходство на 1 и удалите персонажа из сцены. В…]]
    },
    ["talent_040"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет выбранного типа местности и надёжного контекста зоны для проверки/расчёта укрытия.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[Вы так привыкли к местам, где прошло ваше детство, что в похожей обстановке всегда сможете найти укрытие или спрятаться. Выберите один пункт из списка. Находясь в таком месте, вы получаете [i]преимущество[/i] на проверки [i]Скрытности[/i] и +1 к броне от укрытия (см. стр. 204). Этот талант можно приобрести несколько раз, всякий раз выбирая новый тип ландшафта.

• [b]Сельские края:[/b] возделываемые поля, бойни и другие места, связанные с производством еды и воды.

• [b]Феодальные земли:[/b] любые человеческие общества, не являющиеся ульем, кузницей или храмом.

• [b]Кузница:[/b] мануфакторумы, кузни-храмы Омниссии и улицы миров-кузниц.

• [b]Улей:[/b] любые места в городах-ульях – в том числе отравленные топи в подульях.

• [b]Природа:[/b] леса, горы, луга, равнины и другие места, не тронутые цивилизацией.

• [b]Храм:[/b] церкви, соборы, гробницы и улицы миров-храмов.

• [b]Зоны боевых действий:[/b] любые места, где недавно шла война (или идёт прямо сейчас), а также военные города и действующие лагеря.

• [b]Пустоши:[/b] тундры, пустыни и облучённые пустоши за пределами ульев.

• [b]Пустотные корабли:[/b] любые имперские космические суда.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_040]],
        manualEffects = {},
        name = [[Я ЗДЕСЬ КАК ДОМА]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 40,
        summary = [[Вы так привыкли к местам, где прошло ваше детство, что в похожей обстановке всегда сможете найти укрытие или спрятаться. Выберите один пункт из списка. Находясь в таком месте, вы получаете преимущество на проверки…]]
    },
    ["talent_041"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет идемпотентного события завершения создания персонажа для однократного изменения счётчика судьбы.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] этот талант можно взять только при создании персонажа.

Вы невероятно везучи, благословлены Императором или избраны Губительными силами для великих и ужасных целей. Как бы то ни было, вы получаете +1 очко судьбы. Этот талант можно взять только раз.

▎ [b]ИМПЕРСКИЕ СВЯТЫЕ[/b]

▎ Хотя некоторые удобные совпадения или необъяснимые события провозглашают милостью Императора, настоящие чудеса случаются исчезающе редко. Про них ходит много легенд, загадок и суеверий. Творить настоящие чудеса могли лишь живые святые, которых за всю историю Империума было очень немного. С разрешения ведущего персонаж, что выказывает особенно глубокую веру, может второй раз приобрести талант [i]Набожность (Имперский культ)[/i]. Это позволит ему по-новому тратить и сжигать очки судьбы.

▎ Ведущему стоит помнить, что это очень мощные способности, а способный на них чудотворец не сможет долго оставаться в тени. Вокруг такого человека можно выстроить сюжет всей кампании.

▎ [b]ТРАТА ОЧКОВ СУДЬБЫ[/b]

▎ Вы можете потратить очко судьбы, чтобы сотворить маленькое чудо, вознеся краткую молитву и направив Его божественный свет.

▎ • Потратив [i]действие[/i], коснитесь человека и исцелите ему 1 + (ваш бонус Силы воли) ран.

▎ • Если человек, которого вы видите, страдает от какого-либо состояния, вы можете позволить ему игнорировать его до конца сцены.

▎ • Когда существо на [i]дальней[/i] дистанции творит психосилу, вы можете уменьшить количество успехов в его проверке [i]Психического мастерства[/i] на величину своего бонуса Силы воли.

▎ [b]СЖИГАНИЕ ОЧКОВ СУДЬБЫ[/b]

▎ Вы можете жечь очки судьбы, чтобы творить недоступные смертным вещи – воскресить погибшего друга или поднять чудовищно тяжёлую каменную плиту, чтобы дать товарищам отступить. Помог вам Император или кто-то ещё – решать вам, ведущему и зевакам, что видели эти чудеса.

▎ Если у персонажа не осталось очков судьбы, он всё равно может совершить одно великое деяние – ценой своей жизни и становления мучеником.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_041]],
        manualEffects = {},
        name = [[ИЗБРАННИК СУДЬБЫ]],
        requirements = {
            {
                kind = [[manual_review]],
                reason = [[creation_only]],
                sourceText = [[Этот талант можно взять только при создании персонажа.]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[этот талант можно взять только при создании персонажа.]],
        sourceOrder = 41,
        summary = [[Вы невероятно везучи, благословлены Императором или избраны Губительными силами для великих и ужасных целей. Как бы то ни было, вы получаете +1 очко судьбы. Этот талант можно взять только раз.]]
    },
    ["talent_042"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Текущий контекст не отличает лечение персонажа от других проверок Медики; корректно ограничить сложность до объединения модификаторов нельзя.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Медики[/i]

В бою обычно нет времени правильно зашивать раны, но опытный целитель умеет оказывать первую помощь и может подлатать товарищей даже в самых отчаянных обстоятельствах. Когда вы предпринимаете проверку [i]Медики[/i], чтобы вылечить персонажа, её сложность не может стать сложнее [b]средней (+0)[/b].]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_042]],
        manualEffects = {},
        name = [[ПОЛЕВОЙ ВРАЧЕВАТЕЛЬ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[medicae]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Медики*]],
        sourceOrder = 42,
        summary = [[В бою обычно нет времени правильно зашивать раны, но опытный целитель умеет оказывать первую помощь и может подлатать товарищей даже в самых отчаянных обстоятельствах. Когда вы предпринимаете проверку Медики, чтобы…]]
    },
    ["talent_043"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нужен контекст боли/допроса и временный эффект поверх конкретной критической раны.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[Ваша преданность вере так глубока, что заставляет вас забыть о нуждах плоти. Вы счастливы выносить боль, если это нужно на службе Императору – возможно, вы даже считаете телесные страдания более достойной формой поклонения, чем священные гимны и пылкие молитвы.

Все проверки, призванные противостоять боли или допросу, вы бросаете с [i]преимуществом[/i]. Кроме того, когда вы получаете критическую рану, вы можете пройти [b]среднюю (+0) проверку Знаний (Богословие)[/b]. В случае успеха вы игнорируете воздействие критической раны в течение количества раундов, равного вашему бонусу Силы воли – ваша вера будет поддерживать увечную плоть даже тогда, когда многие другие уже пали бы. Когда воздействие таланта закончится, критическая рана подействует на вас по общим правилам.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_043]],
        manualEffects = {},
        name = [[ФЛАГЕЛЛАНТ]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 43,
        summary = [[Ваша преданность вере так глубока, что заставляет вас забыть о нуждах плоти. Вы счастливы выносить боль, если это нужно на службе Императору – возможно, вы даже считаете телесные страдания более достойной формой…]]
    },
    ["talent_044"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Текущий testContext не передаёт состав зоны и состояние союзника; не следует подменять это общим ignoreCover.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Стрельбы[/i]

Наступление товарищей может пробить брешь в обороне врага и позволит вам выбрать наилучшую цель. Когда вы предпринимаете стрелковую атаку по врагу, что находится в той же зоне, что и ваш союзник (который не прячется), ваша атака игнорирует часть укрытия – броня укрытия падает на 2.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_044]],
        manualEffects = {},
        name = [[ФЛАНКИРУЮЩИЙ ОГОНЬ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[ranged]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Стрельбы*]],
        sourceOrder = 44,
        summary = [[Наступление товарищей может пробить брешь в обороне врага и позволит вам выбрать наилучшую цель. Когда вы предпринимаете стрелковую атаку по врагу, что находится в той же зоне, что и ваш союзник (который не прячется),…]]
    },
    ["talent_045"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Вместимость аугметик рассчитывается в подсистеме экипировки/прогрессии Листа 2; API связи не содержит такого модификатора.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Техники[/i]

Культ Омниссии говорит, что плоть во всём уступает совершенной машине, и вы принимаете это учение. Отныне предельное количество аугметики, что вы можете себе установить (см. стр. 152), равно вашему удвоенному бонусу Выносливости.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_045]],
        manualEffects = {},
        name = [[ПЛОТЬ СЛАБА]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[tech]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Техники*]],
        sourceOrder = 45,
        summary = [[Культ Омниссии говорит, что плоть во всём уступает совершенной машине, и вы принимаете это учение. Отныне предельное количество аугметики, что вы можете себе установить (см. стр. 152), равно вашему удвоенному бонусу…]]
    },
    ["talent_046"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет разрешения ведущего и безопасного добавления специальных строк навыков через API прогрессии.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] при создании персонажа или с разрешения ведущего (также см. [b]Запретное знание[/b]).

Благодаря случайности, запретным исследованиям или по приказу своего покровителя вы получили доступ к тайным сведениям. Всякий раз, когда вы приобретаете этот талант, вы получаете доступ к одной из следующих специализаций:

• Языки (Запретные)

• Знания (Запретные)

• Медика (Запретная)

▎ [b]ЗАПРЕТНОЕ ЗНАНИЕ[/b]

▎ Разрешение на покупку таланта [i]Запретные тайны[/i] даёт ведущий. Помните, что само обладание недозволенными сведениями делает вас целью для Инквизиции (если она узнает о вашей осведомлённости). Изредка запретным знанием может поделиться сам покровитель – если владеет им и готов довериться вам. Те, кому не везёт, узнают нечто запретное на собственном опыте – например, столкнувшись с нечестивым артефактом или шпионя за ксеносами. Так или иначе, если ведущий позволит взять этот талант, потраченный на него опыт будет символизировать усилия, что пришлось приложить, чтобы усвоить запретное знание.

▎ Улучшения в запретных специализациях могут нести самые разные проблемы и опасности. Империум помнит, что знание – это сила, и сознаёт, что некоторые знания могут быть очень опасны, и чтобы защитить человечество, его нужно прятать. Самые опасные ереси хранят под замком, подальше от любопытных глаз, и делятся ими лишь с особыми людьми в исключительных обстоятельствах.

▎ Желание изучить столь тёмные и еретические материи означает, что у персонажа есть доступ к ним и кто-то, способный послужить наставником. Кроме того, у изучения запрещённых текстов должны быть и духовные последствия – ведущий может даже присудить за это очки порчи (см. стр. 220). Наконец, хвастовство познаниями в таких областях может привлечь нежелательное внимание других заинтересованных сторон – от хаосопоклонников до инквизиторов и всех, кто посередине.]],
        detachedBlocks = {
            [[ЗАПРЕТНЫЕ ТАЙНЫ: примечание «Запретное знание»]]
        },
        effects = {},
        id = [[talent_046]],
        manualEffects = {},
        name = [[ЗАПРЕТНЫЕ ТАЙНЫ]],
        requirements = {
            {
                kind = [[manual_review]],
                reason = [[gm_permission_or_creation]],
                sourceText = [[Только при создании персонажа или с разрешения ведущего; наличие разрешения/происхождение таланта не хранится в проверяемых данных листа.]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[при создании персонажа или с разрешения ведущего (также см. **Запретное знание**).]],
        sourceOrder = 46,
        summary = [[Благодаря случайности, запретным исследованиям или по приказу своего покровителя вы получили доступ к тайным сведениям. Всякий раз, когда вы приобретаете этот талант, вы получаете доступ к одной из следующих…]]
    },
    ["talent_047"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет проекта подделки с сохранением результата и связанного объекта влияния/документа.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] по два улучшения [i]Языков[/i] и [i]Знаний[/i]

Вы умеете подделывать документы, что позволяет вам влиять на определённые службы. От того, на кого вы хотите получить влияние, зависит умение, проверку которого нужно бросать. Попытка составить поддельный документ занимает целый день. Вот несколько примеров, но ведущий может добавить свои:

• [b]Адептус Администратум:[/b] [i]Знания (Адептус Терра)[/i]

• [b]Адептус Министорум:[/b] [i]Знания (Богословие)[/i]

• [b]Инквизиция:[/b] [i]Языки (Шифры)[/i]

• [b]Династия вольных торговцев:[/b] [i]Языки (Высокий готический)[/i]

Сложность проверок зависит от того, сколько влияния вы хотите получить благодаря фальшивому документу:

• Трудная (-10): +1 к [i]влиянию[/i]

• Сложная (-20): +2 к [i]влиянию[/i]

• Очень сложная (-30): +3 к [i]влиянию[/i]

Запомните, сколько успехов вы набрали, составив фальшивку. Когда кто-то будет изучать ваш документ, чтобы увериться в его подлинности, он будет бросать встречную проверку [i]Логики (Оценки)[/i] против количества успехов, что вы набрали, составляя подделку.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_047]],
        manualEffects = {},
        name = [[ПОДДЕЛЬНЫЕ ДОКУМЕНТЫ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[linguistics]]
            },
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[lore]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[по два улучшения *Языков* и *Знаний*]],
        sourceOrder = 47,
        summary = [[Вы умеете подделывать документы, что позволяет вам влиять на определённые службы. От того, на кого вы хотите получить влияние, зависит умение, проверку которого нужно бросать. Попытка составить поддельный документ…]]
    },
    ["talent_048"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Требуется перестройка мультицелевого разрешения атаки и точный атомарный расход боеприпасов.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] три улучшения [i]Стрельбы[/i]

Взяв в руки скорострельное оружие, вы превращаетесь в грозного врага. Если у вашего оружия есть свойство [i]Длинная очередь[/i] (см. стр. 125), то вы можете потратить вдвое больше боеприпасов, чем указывает [i]Длинная очередь[/i], чтобы одной атакой поразить всех врагов в целой зоне. Если при этом ваше оружие имеет свойство [i]Разлёт[/i] (см. стр. 125), оно действует на всех существ на [i]ближней[/i] дистанции от цели, а не только в [i]непосредственной близости[/i] от неё.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_048]],
        manualEffects = {},
        name = [[ФАНАТИЧНЫЙ ОБСТРЕЛ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 3,
                skill = [[ranged]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[три улучшения *Стрельбы*]],
        sourceOrder = 48,
        summary = [[Взяв в руки скорострельное оружие, вы превращаетесь в грозного врага. Если у вашего оружия есть свойство Длинная очередь (см. стр. 125), то вы можете потратить вдвое больше боеприпасов, чем указывает Длинная очередь,…]]
    },
    ["talent_049"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нужен полноценный временный боевой статус с принудительным выбором цели и правилами окончания.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[Вы умеете вводить себя в кипящую ярость. В качестве свободного действия пройдите [b]среднюю (+0) проверку Силы воли[/b], чтобы впасть в неистовство. При этом вы получаете +1 к бонусу Силы и невосприимчивость к состоянию [i]Страх[/i]. В свой ход вы обязаны пытаться вступить в схватку с ближайшим врагом. Неистовство продолжается, пока вокруг есть враги, или пока вы не получите состояние [i]Оглушение[/i] или [i]Без сознания[/i].

Этот талант можно приобретать несколько раз, всякий раз выбирая один пункт из списка:

• [b]Неистовый, но хладнокровный:[/b] вы можете пройти [b]трудную (-10) проверку Дисциплины (Самообладание)[/b] в качестве [i]действия[/i], чтобы прервать неистовство.

• [b]Неистовый и бесстрашный:[/b] всякий раз, когда вы должны получить состояние [i]Страх[/i], вместо этого вы впадаете в неистовство.

• [b]Неистовый и неостановимый:[/b] раз в ход вы, когда вы убиваете врага, будучи в неистовстве, вы можете немедленно совершить [i]движение[/i] или предпринять другое [i]действие[/i].]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_049]],
        manualEffects = {},
        name = [[НЕИСТОВСТВО]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 49,
        summary = [[Вы умеете вводить себя в кипящую ярость. В качестве свободного действия пройдите среднюю (+0) проверку Силы воли, чтобы впасть в неистовство. При этом вы получаете +1 к бонусу Силы и невосприимчивость к состоянию Страх.…]]
    },
    ["talent_050"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет единого хука поддержки/удаления состояний и отложенного события смерти.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Взаимопонимания (Обаяние)[/i]

Вы находите что-то смешное даже в самых мрачных обстоятельствах, и ваши шутки могут поднять дух товарищей и помочь выжить. Потратьте [i]действие[/i] на проверку [i]Взаимопонимания (Обаяние)[/i], чтобы разрядить обстановку чёрным юмором.

• Если ваш соратник страдает от [i]Усталости[/i] или [i]Страха[/i], трата действия и успех в [b]средней (+0) проверке Взаимопонимания (Обаяние)[/b] избавят его от этого состояния.

• Если ваш соратник страдает от [i]Оглушения[/i], трата [i]действия[/i] и успех в [b]средней (+0) проверке Взаимопонимания (Обаяние)[/b] избавят его от этого состояния.

• Если ваш соратник умирает, вы можете пройти [b]среднюю (+0) проверку Взаимопонимания (Обаяние)[/b], чтобы он не умер в конце раунда, а прожил ещё 1+X раундов, где X – количество успехов.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_050]],
        manualEffects = {},
        name = [[ВИСЕЛЬНЫЙ ЮМОР]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Обаяние]],
                skill = [[rapport]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Взаимопонимания (Обаяние)*]],
        sourceOrder = 50,
        summary = [[Вы находите что-то смешное даже в самых мрачных обстоятельствах, и ваши шутки могут поднять дух товарищей и помочь выжить. Потратьте действие на проверку Взаимопонимания (Обаяние), чтобы разрядить обстановку чёрным…]]
    },
    ["talent_051"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нужен парный бросок и управляемое состояние говорящего/цели с повторными проверками.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] одно улучшение [i]Языков[/i]

«Готической тарабарщиной» вы выказываете свой поток сознания, которым можете сбить цель с толку и похоронить под потоками словесного мусора.

Вы можете выдать поток [i]готической тарабарщины[/i], пройдя [b]встречную проверку Взаимопонимания (Обаяние) против Дисциплины (Самообладание)[/b] цели, которая должна знать тот язык, на котором вы собрались говорить. Ни вы, ни цель не должны находиться в бою. В случае победы цель считается [i]оглушённой[/i] до тех пор, пока вы не перестанете заговаривать ей зубы, и может лишь ошеломлённо пялиться на вас, пытаясь понять, что вы несёте. Цель может предпринимать новую проверку [i]Дисциплины (Самообладание)[/i] против вашего [i]Взаимопонимания (Обаяние)[/i] в конце каждого своего хода или когда ведущий сочтёт уместным – никакой поток [i]готической тарабарщины[/i] не заставит человека не обращать внимания на перестрелку!]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_051]],
        manualEffects = {},
        name = [[ГОТИЧЕСКАЯ ТАРАБАРЩИНА]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 1,
                skill = [[linguistics]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[одно улучшение *Языков*]],
        sourceOrder = 51,
        summary = [[«Готической тарабарщиной» вы выказываете свой поток сознания, которым можете сбить цель с толку и похоронить под потоками словесного мусора.]]
    },
    ["talent_052"] = {
        aliases = {},
        automationNote = [[Эффект остаётся ручным: нет устойчивой связи защищаемого союзника с атакующим событием, проверки дистанции и атомарного перемещения защитника из схватки.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] три улучшения [i]Рефлексов[/i]

Вы достаточно быстры, чтобы перехватить удар или выстрел, предназначенный соратнику. В начале боя в качестве свободного действия выберите одного соратника в пределах [i]средней[/i] дистанции. Вы станете его защищать (см. [b]«Защита»[/b] на стр. 207). Если этот соратник будет атакован, а вы по-прежнему будете находиться в пределах [i]средней[/i] дистанции, вы можете немедленно передвинуться, чтобы защитить его. Если при этом вы выйдете из [i]схватки[/i] (см. стр. 212), противники будут атаковать вас с [i]помехой[/i].]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_052]],
        manualEffects = {},
        name = [[СПАСИТЕЛЬ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 3,
                skill = [[reflexes]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[три улучшения *Рефлексов*]],
        sourceOrder = 52,
        summary = [[Вы достаточно быстры, чтобы перехватить удар или выстрел, предназначенный соратнику. В начале боя в качестве свободного действия выберите одного соратника в пределах средней дистанции. Вы станете его защищать (см.…]]
    },
    ["talent_053"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Бросок не содержит подтверждённую пару пистолетов и источник штрафа за бой двумя руками.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] талант [i]Амбидекстрия[/i], два улучшения [i]Стрельбы (Пистолеты)[/i]

Вы наловчились стрелять из двух пистолетов сразу не хуже, чем из одного. Вы не страдаете от [i]помехи[/i], когда атакуете двумя единицами стрелкового оружия одновременно. Правила на [b]бой двумя руками[/b] см. на стр. 214.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_053]],
        manualEffects = {},
        name = [[АКИМБО]],
        requirements = {
            {
                kind = [[talent]],
                talentId = [[talent_005]]
            },
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Пистолеты]],
                skill = [[ranged]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[талант *Амбидекстрия*, два улучшения *Стрельбы (Пистолеты)*]],
        sourceOrder = 53,
        summary = [[Вы наловчились стрелять из двух пистолетов сразу не хуже, чем из одного. Вы не страдаете от помехи, когда атакуете двумя единицами стрелкового оружия одновременно. Правила на бой двумя руками см. на стр. 214.]]
    },
    ["talent_054"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нужны выбор типа врага, распознавание цели, временное состояние и проверки завершения в конце хода.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[i]«Ненавидь! Ненавидь! Ненавидь! Это чувство так же чисто, как и глубоко! Ненавидь! Ненавидь! Ненавидь! Дай ненависти свободу, дай ей волю!»[/i]
— имперский псалтырь, том IV

Ярость служит вам оружием. Выберите, что вы ненавидете – к примеру, ксеносов, еретиков или бандитов. Когда вы встречаетесь с ненавистным врагом, вы должны пройти [b]трудную (-10) проверку Дисциплины (Самообладание)[/b]. В случае провала вы получите [i]преимущество[/i] в проверках [i]Дисциплины (Страх)[/i] и +1 успех ко всем проверкам атаки, а также будете обязаны немедленно попытаться перебить своих врагов самым быстрым и смертоносным способом. В конце каждого вашего хода вам позволен ещё один [b]трудный (-10) бросок Дисциплины (Самообладание)[/b] – в случае успеха вам удастся успокоиться. Иначе припадок закончится лишь, когда вы упадёте без сознания или когда врагов в поле зрения не останется.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_054]],
        manualEffects = {},
        name = [[НЕНАВИСТЬ]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 54,
        summary = [[«Ненавидь! Ненавидь! Ненавидь! Это чувство так же чисто, как и глубоко! Ненавидь! Ненавидь! Ненавидь! Дай ненависти свободу, дай ей волю!» — имперский псалтырь, том IV]]
    },
    ["talent_055"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет хука после подтверждённого урона с сохранённой целью и зоны.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] три улучшения [i]Рефлексов (Акробатика)[/i]

Ударив врага, вы можете воспользоваться его замешательством, чтобы резко сменить позицию. Нанеся врагу хотя бы одну рану или критическую рану, вы можете за свободное действие пройти [b]проверку Рефлексов (Акробатика)[/b], чтобы совершить [i]Выход из боя[/i] и переместиться в соседнюю зону.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_055]],
        manualEffects = {},
        name = [[УДАРИЛ-ОТСТУПИЛ]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 3,
                name = [[Акробатика]],
                skill = [[reflexes]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[три улучшения *Рефлексов (Акробатика)*]],
        sourceOrder = 55,
        summary = [[Ударив врага, вы можете воспользоваться его замешательством, чтобы резко сменить позицию. Нанеся врагу хотя бы одну рану или критическую рану, вы можете за свободное действие пройти проверку Рефлексов (Акробатика), чтобы…]]
    },
    ["talent_056"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет инвентарного статуса скрытого предмета и единого действия обыска с типом средства.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[Вы прекрасно умеете прятать маленькие предметы – в крохотных карманах на одежде или в полостях своей аугметики.

Вы можете спрятать на себе один маленький предмет – не больше вашей ладони. Любой, кто обыскивает вас, должен пройти [b]сложную (-20) проверку Бдительности (Осязание), Ловкости рук (Карманные кражи) или Логики (Следствие)[/b], чтобы найти спрятанный предмет. Если обыскивающий применяет ауспик или киберпса, сложность падает до [b]средней (+0)[/b].]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_056]],
        manualEffects = {},
        name = [[ПОТАЙНЫЕ КАРМАНЫ]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 56,
        summary = [[Вы прекрасно умеете прятать маленькие предметы – в крохотных карманах на одежде или в полостях своей аугметики.]]
    },
    ["talent_057"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет интеграции с таблицей случайных талантов и подтверждаемого этапа создания.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[Кто-то потратил немало времени и сил на гипнотическое вложение знаний или умений. Вы не можете вспомнить, как учились этому – до сего дня навык дремал у вас в подсознании. Сейчас он пробудился – сделайте два броска по [b]таблице случайных талантов[/b] и запишите их себе. Гипнообучение можно приобрести только раз.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_057]],
        manualEffects = {},
        name = [[ГИПНООБУЧЕНИЕ]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 57,
        summary = [[Кто-то потратил немало времени и сил на гипнотическое вложение знаний или умений. Вы не можете вспомнить, как учились этому – до сего дня навык дремал у вас в подсознании. Сейчас он пробудился – сделайте два броска по…]]
    },
    ["talent_058"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нужен перенос эффекта конкретного предмета на группу союзников в пределах дистанции.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] одно улучшение [i]Знаний (Богословие)[/i] и одно улучшение [i]Командования[/i]

Когда вы воздеваете символ своей веры над головой, в сердцах ваших товарищей вспыхивает пламя. Когда вы держите священный символ (см. стр. 148), все соратники в пределах [i]средней[/i] дистанции также получают преимущества от него.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_058]],
        manualEffects = {},
        name = [[ИКОНОНОСЕЦ]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 1,
                name = [[Богословие]],
                skill = [[lore]]
            },
            {
                kind = [[skill_advancement]],
                min = 1,
                skill = [[presence]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[одно улучшение *Знаний (Богословие)* и одно улучшение *Командования*]],
        sourceOrder = 58,
        summary = [[Когда вы воздеваете символ своей веры над головой, в сердцах ваших товарищей вспыхивает пламя. Когда вы держите священный символ (см. стр. 148), все соратники в пределах средней дистанции также получают преимущества от…]]
    },
    ["talent_059"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Общие навыки и категория resistance не позволяют без отдельного признака определить тип угрозы/исследования.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] Интеллект ниже 30, никаких запретных специализаций

Имперский культ превозносит невежество как лучшую защиту от еретических мыслей. Ваша выдающаяся ограниченность спасает вас от поползновений демонов Варпа. Вы получаете +4 успеха ко всем проверкам на сопротивление порче (см. стр. 220), психосилам и влиянию демонов. Увы, вы также получаете -4 успеха ко всем проверкам, связанным с исследованиями, выслеживанием и попытками вспомнить сведения о демонах, псайкерах и ксеносах.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_059]],
        manualEffects = {},
        name = [[НЕВЕДЕНИЕ – ЩИТ МОЙ]],
        requirements = {
            {
                attribute = [[int]],
                kind = [[attribute]],
                max = 29
            },
            {
                kind = [[manual_review]],
                reason = [[forbidden_specializations]],
                sourceText = [[Никаких запретных специализаций; в текущей модели листа нет утверждённого признака/перечня таких специализаций.]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[Интеллект ниже 30, никаких запретных специализаций]],
        sourceOrder = 59,
        summary = [[Имперский культ превозносит невежество как лучшую защиту от еретических мыслей. Ваша выдающаяся ограниченность спасает вас от поползновений демонов Варпа. Вы получаете +4 успеха ко всем проверкам на сопротивление порче…]]
    },
    ["talent_060"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет источника состава зоны и линии видимости союзников в момент броска.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Командования (Лидерство)[/i]

Ваше присутствие наполняет соратников рвением. Все соратники в вашей зоне, что могут вас видеть, получают [i]преимущество[/i] в проверках [i]Дисциплины[/i].]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_060]],
        manualEffects = {},
        name = [[ВДОХНОВЛЯЮЩЕЕ ПРИСУТСТВИЕ]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Лидерство]],
                skill = [[presence]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Командования (Лидерство)*]],
        sourceOrder = 60,
        summary = [[Ваше присутствие наполняет соратников рвением. Все соратники в вашей зоне, что могут вас видеть, получают преимущество в проверках Дисциплины.]]
    },
    ["talent_061"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет выбранной службы и утверждённого ведущим наследства в структуре персонажа.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] этот талант можно взять только при создании персонажа.

Вам суждено унаследовать нечто значимое – возможно, вы отпрыск планетарного губернатора, сын вольного торговца или преемник влиятельного криминального босса (вы можете придумать и свой вариант). Вы получаете +1 к [i]влиянию[/i] на соответствующую службу – предполагается, что вы будете продолжать дело своих предков. Если ведущий сочтёт это уместным, вы можете [b]получить наследство[/b] (см. ниже).

Также этот талант может оказывать иное влияние – хорошее или дурное. Например, вы можете быть потомком одного из домов Навис Нобилите и потому иметь доступ к специализации [i]Ориентирование (Варп)[/i] (см. стр. 97). Вы даже можете происходить из семейства, заражённого генокрадами – говорят, они водятся в секторе.

▎ [b]НАСЛЕДСТВО[/b]

▎ Обстоятельства вашего рождения взвалили на вас какое-то бремя – например, нелюбимые обязанности или фамильных врагов, с которыми вы ни разу до этого не встречались – но с ними же пришли и преимущества. По решению ведущего вы можете получить дополнительное снаряжение, владения и вложения (см. стр. 231) на сумму в 5000 соляров.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_061]],
        manualEffects = {},
        name = [[НАСЛЕДНИК]],
        requirements = {
            {
                kind = [[manual_review]],
                reason = [[creation_only]],
                sourceText = [[Этот талант можно взять только при создании персонажа.]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[этот талант можно взять только при создании персонажа.]],
        sourceOrder = 61,
        summary = [[Вам суждено унаследовать нечто значимое – возможно, вы отпрыск планетарного губернатора, сын вольного торговца или преемник влиятельного криминального босса (вы можете придумать и свой вариант). Вы получаете +1 к влиянию…]]
    },
    ["talent_062"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет подтверждаемого флага нарушения закона у цели; общая социальная проверка не доказывает условие.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Знаний (Адептус Терра)[/i]

Лекс Империалис состоит из множества сложных законов, которые сберегают Империум, и вы знаете, как их использовать – или умеете правильно угрожать их применением. Предпринимая проверку [i]Взаимопонимания[/i] или [i]Командования[/i], вы можете сослаться на закон и получить X бонусных успехов к проверке. X равен количеству улучшений [i]Знаний (Адептус Терра)[/i], что у вас есть. Это работает только против тех, кто как-либо нарушал закон.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_062]],
        manualEffects = {},
        name = [[СЛУГА ЗАКОНА]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Адептус Терра]],
                skill = [[lore]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Знаний (Адептус Терра)*]],
        sourceOrder = 62,
        summary = [[Лекс Империалис состоит из множества сложных законов, которые сберегают Империум, и вы знаете, как их использовать – или умеете правильно угрожать их применением. Предпринимая проверку Взаимопонимания или Командования,…]]
    },
    ["talent_063"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет контекста намерения льстить и ранга/статуса цели.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[Вы – лизоблюд, подпевала, льстец и холуй. Впрочем, это позволяет вам получать то, что вы хотите. Все проверки, призванные подлизаться к вышестоящему, вы бросаете с [i]преимуществом[/i].

▎ [b]ГОРЬКОЕ НАСЛЕДИЕ[/b]

▎ Родство с некоторыми семействами – особенно навигаторами и культами генокрадов – оказывает огромный повествовательный эффект и нарушает обычный ход игры. Навигаторы могут зреть в Варп и наделены третьим глазом, взор которого убивает на месте, а потому они представляют собой слишком ценный ресурс, чтобы Империум мог позволить им делать, что вздумается. Культисты генокрадов – это и вовсе фанатичные члены ксенокульта, которыми управляет нечеловеческая воля и многие из которых вынуждены скрываться от чужих глаз. Они введены в игру для того, чтобы у вас была возможность пережить уникальный игровой опыт, но их применение требует тщательного обсуждения этого с ведущим. В конце концов, шайка генокрадских культистов на службе покровителя-магоса может выдавать себя за верноподданных, осторожно проникать на имперские миры и подрывать их защиту – отличный вариант для игр про шпионов и мятежников!]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_063]],
        manualEffects = {},
        name = [[ПОДХАЛИМ]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 63,
        summary = [[Вы – лизоблюд, подпевала, льстец и холуй. Впрочем, это позволяет вам получать то, что вы хотите. Все проверки, призванные подлизаться к вышестоящему, вы бросаете с преимуществом.]]
    },
    ["talent_064"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нужны происхождение критической раны и классификация прямого противостояния конкретной цели.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Стойкости[/i]

Вы не боитесь погибнуть во имя Бога-Императора. Если на службе Ему вы получили хотя бы одну критическую рану, о которой ещё не позаботились, вы получаете +X дополнительных успехов в проверках. X равен вашему бонусу Силы воли. Этот бонус применяется только в проверках, связанных с прямым противостоянием вашим врагам.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_064]],
        manualEffects = {},
        name = [[МУЧЕНИЧЕСТВО]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[fortitude]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Стойкости*]],
        sourceOrder = 64,
        summary = [[Вы не боитесь погибнуть во имя Бога-Императора. Если на службе Ему вы получили хотя бы одну критическую рану, о которой ещё не позаботились, вы получаете +X дополнительных успехов в проверках. X равен вашему бонусу Силы…]]
    },
    ["talent_065"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Требуется транзакция нескольких состояний травмы и подтверждение действия с целевым персонажем.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] одно улучшение [i]Медики (Запретное)[/i] любого типа

Вы нашли запретные пути сохранять жизнь и конечности своих пациентов, хотя ваши радикальные методы выглядят жутковато. Потратив [i]действие[/i], вы можете быстро прооперировать соратника в [i]непосредственной близости[/i]. Такая операция либо превратит [i]серьёзный перелом[/i] в [i]малый[/i], либо вылечит [i]малый перелом[/i]. При этом вы не снимаете критические раны – напротив, вы увеличиваете критические раны пациента на +1, но зато он больше не будет страдать от последствий [i]серьёзного[/i] или [i]малого перелома[/i].]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_065]],
        manualEffects = {},
        name = [[МЕДИК-ВОЛЬНОДУМЕЦ]],
        requirements = {
            {
                kind = [[manual_review]],
                reason = [[forbidden_specialization_type]],
                sourceText = [[Одно улучшение Медики (Запретное) любого типа; требуется классификация специализаций по типу, которой пока нет в модели листа.]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[одно улучшение *Медики (Запретное)* любого типа]],
        sourceOrder = 65,
        summary = [[Вы нашли запретные пути сохранять жизнь и конечности своих пациентов, хотя ваши радикальные методы выглядят жутковато. Потратив действие, вы можете быстро прооперировать соратника в непосредственной близости. Такая…]]
    },
    ["talent_066"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет подтверждённого источника психического урона/чтения в едином API событий.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Дисциплины (Психосилы)[/i]

Открытый разум подобен крепости, чьи ворота распахнуты и лишены стражи, но ворота вашего разума заперты накрепко. Ваши мысли нельзя прочитать никакой психосилой. Любой урон, что вам наносят психосилы, уменьшается на величину вашего бонуса Силы воли.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_066]],
        manualEffects = {},
        name = [[ПСИХИЧЕСКАЯ КРЕПОСТЬ]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Психосилы]],
                skill = [[discipline]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Дисциплины (Психосилы)*]],
        sourceOrder = 66,
        summary = [[Открытый разум подобен крепости, чьи ворота распахнуты и лишены стражи, но ворота вашего разума заперты накрепко. Ваши мысли нельзя прочитать никакой психосилой. Любой урон, что вам наносят психосилы, уменьшается на…]]
    },
    ["talent_067"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нарративное условие требует истории прослушивания и знания языка; бросок не обязателен.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] по два улучшения [i]Бдительности (Слух)[/i] и [i]Взаимопонимания (Обман)[/i]

Благодаря особым хирургическим операциям, врождённому таланту или голосовым упражнениям вы научились изображать чужую речь и тембр. Вы можете говорить голосом того человека, речь которого слушали хотя бы час. Вы не можете говорить так на языках, которых не знаете.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_067]],
        manualEffects = {},
        name = [[ПОДРАЖАТЕЛЬ]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Слух]],
                skill = [[awareness]]
            },
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Обман]],
                skill = [[rapport]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[по два улучшения *Бдительности (Слух)* и *Взаимопонимания (Обман)*]],
        sourceOrder = 67,
        summary = [[Благодаря особым хирургическим операциям, врождённому таланту или голосовым упражнениям вы научились изображать чужую речь и тембр. Вы можете говорить голосом того человека, речь которого слушали хотя бы час. Вы не…]]
    },
    ["talent_068"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нужно одноразово связать успешное наставничество со следующим конкретным броском другого персонажа.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Командования (Лидерство)[/i]

Вы умеете наставлять других выполнять знакомую вам работу. Потратив [i]действие[/i], вы можете предпринять [b]среднюю (+0) проверку Командования (Лидерства)[/b], чтобы помочь товарищу или подчинённому. В случае успеха он может для следующей проверки применять ваше умение, а не своё.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_068]],
        manualEffects = {},
        name = [[НАСТАВНИК]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Лидерство]],
                skill = [[presence]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Командования (Лидерство)*]],
        sourceOrder = 68,
        summary = [[Вы умеете наставлять других выполнять знакомую вам работу. Потратив действие, вы можете предпринять среднюю (+0) проверку Командования (Лидерства), чтобы помочь товарищу или подчинённому. В случае успеха он может для…]]
    },
    ["talent_069"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет точного маркера действия «вскрытие»; навык Медики используется и для других тестов.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Медики (Люди)[/i]

Вы получаете [i]преимущество[/i], когда проводите вскрытие, чтобы определить причину смерти и изучить нарушения в организме.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_069]],
        manualEffects = {},
        name = [[ПАТОЛОГОАНАТОМ]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Люди]],
                skill = [[medicae]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Медики (Люди)*]],
        sourceOrder = 69,
        summary = [[Вы получаете преимущество, когда проводите вскрытие, чтобы определить причину смерти и изучить нарушения в организме.]]
    },
    ["talent_070"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нужен отдельный выбор исхода атаки и безопасный хук наложения состояния вместо урона.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] три улучшения [i]Медики[/i]

Вы способны определять состояние здоровья пациента по его крови и умеете пускать её. Совершив успешную атаку в ближнем бою, вы можете вместо нанесения урона дать врагу состояние [i]Кровотечение[/i].]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_070]],
        manualEffects = {},
        name = [[КРОВОПУСКАТЕЛЬ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 3,
                skill = [[medicae]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[три улучшения *Медики*]],
        sourceOrder = 70,
        summary = [[Вы способны определять состояние здоровья пациента по его крови и умеете пускать её. Совершив успешную атаку в ближнем бою, вы можете вместо нанесения урона дать врагу состояние Кровотечение.]]
    },
    ["talent_071"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Предел веса рассчитывается подсистемой снаряжения Листа 2; она пока не получает модификатор от IMTalent.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Стойкости (Неустанность)[/i]

Вы сильны как грокс и способны таскать намного больше вещей, чем другие люди. Предельный вес, который вы можете носить, равен $2 \times \text{Бонус Силы} + \text{бонус Выносливости}$.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_071]],
        manualEffects = {},
        name = [[НОСИЛЬЩИК]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Неустанность]],
                skill = [[fortitude]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Стойкости (Неустанность)*]],
        sourceOrder = 71,
        summary = [[Вы сильны как грокс и способны таскать намного больше вещей, чем другие люди. Предельный вес, который вы можете носить, равен $2 \times \text{Бонус Силы} + \text{бонус Выносливости}$.]]
    },
    ["talent_072"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет событийного результата встречной защиты от психосилы с идентификатором вражеского псайкера.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] талант [i]Псайкер[/i]

Рискнувший вторгнуться в ваш разум получит могучий отпор. Когда вы побеждаете во встречной проверке Силы воли, предпринятой против вражеской психосилы, сотворивший её псайкер получает количество ран, равное разнице в успехах, что вы набрали во встречной проверке.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_072]],
        manualEffects = {},
        name = [[ПСИХИЧЕСКОЕ ПРОКЛЯТИЕ]],
        requirements = {
            {
                kind = [[talent]],
                talentId = [[talent_074]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[талант *Псайкер*]],
        sourceOrder = 72,
        summary = [[Рискнувший вторгнуться в ваш разум получит могучий отпор. Когда вы побеждаете во встречной проверке Силы воли, предпринятой против вражеской психосилы, сотворивший её псайкер получает количество ран, равное разнице в…]]
    },
    ["talent_073"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Необходимо подтверждение добровольного риска/числа зарядов и связать его с конкретным броском психосилы.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] талант [i]Псайкер[/i]

Открывая разум Эмпиреям, вы можете направить поток его ревущих энергий, чтобы усилить свои способности. Такое могущество сопряжено с огромным риском. Когда вы творите психосилу, вы можете (но не обязаны) получить количество варп-зарядов, равное вашему бонусу Силы воли. Если вы успешно сотворите психосилу, вы получите +1 успех за каждый варп-заряд, что получили, используя этот талант.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_073]],
        manualEffects = {},
        name = [[ПСИХИЧЕСКИЙ ПОТОК]],
        requirements = {
            {
                kind = [[talent]],
                talentId = [[talent_074]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[талант *Псайкер*]],
        sourceOrder = 73,
        summary = [[Открывая разум Эмпиреям, вы можете направить поток его ревущих энергий, чтобы усилить свои способности. Такое могущество сопряжено с огромным риском. Когда вы творите психосилу, вы можете (но не обязаны) получить…]]
    },
    ["talent_074"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Это прогрессия персонажа и выбор контента, а не единичный модификатор броска.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] вы не можете иметь талант [i]Пустой[/i] (его нельзя взять даже во время создания персонажа).

За гранью бытия лежит Имматериум – он недостижим для восприятия большинства существ в галактике, но вы не относитесь к большинству. Вы – псайкер, и знаете о существовании Варпа, хотя можете не понимать его. Вы способны черпать из него силу и направлять её в тварный мир.

Использование энергий Варпа очень опасно – и смерть остаётся далеко не самой неприятной возможностью. Имея этот талант, вы можете творить психосилы (см. стр. 158) и имеете право приобретать улучшения умения [i]Психическое мастерство[/i] (см. стр. 98), а также специализацию [i]Бдительность (Психическое чутьё)[/i].

Получая этот талант, вы изучаете одну малую психосилу (см. стр. 114). Кроме того, выберите одну дисциплину (см. стр. 160) и немедленно получите из неё одну психосилу. Вы можете покупать дополнительные малые психосилы за 60 очков, а психосилы из известных вам дисциплин – за 100.

Вы можете приобретать этот талант количество раз, равное вашему бонусу Силы воли. Каждый следующий раз даёт вам доступ к новой дисциплине и одну психосилу из неё.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_074]],
        manualEffects = {},
        name = [[ПСАЙКЕР]],
        requirements = {
            {
                kind = [[incompatible_talent]],
                talentId = [[talent_009]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[вы не можете иметь талант *Пустой* (его нельзя взять даже во время создания персонажа).]],
        sourceOrder = 74,
        summary = [[За гранью бытия лежит Имматериум – он недостижим для восприятия большинства существ в галактике, но вы не относитесь к большинству. Вы – псайкер, и знаете о существовании Варпа, хотя можете не понимать его. Вы способны…]]
    },
    ["talent_075"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет хука старта боя, который управляет инициативной очередью и атомарно разрешает раннюю атаку.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] по два улучшения [i]Рефлексов[/i] и [i]Стрельбы (Пистолеты)[/i]

Вы знаете, что всегда должны стрелять первым. Когда начинается бой, вы можете выхватить пистолет и выстрелить раньше всех, независимо от порядка инициативы. Если вы были захвачены [i]внезапностью[/i], вы должны пройти [b]сложную (-20) проверку Рефлексов[/b], чтобы воспользоваться этим талантом.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_075]],
        manualEffects = {},
        name = [[БЫСТРОЕ ВЫХВАТЫВАНИЕ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[reflexes]]
            },
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Пистолеты]],
                skill = [[ranged]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[по два улучшения *Рефлексов* и *Стрельбы (Пистолеты)*]],
        sourceOrder = 75,
        summary = [[Вы знаете, что всегда должны стрелять первым. Когда начинается бой, вы можете выхватить пистолет и выстрелить раньше всех, независимо от порядка инициативы. Если вы были захвачены внезапностью, вы должны пройти сложную…]]
    },
    ["talent_076"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет выбранной специализации таланта и корректного изменения стоимости действия во всех меню перезарядки.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] по два улучшения [i]Ловкости рук[/i] и [i]Стрельбы[/i]

Вы умеете перезаряжать ваше оружие быстрее, чем многие другие. Выберите специализацию умения [i]Стрельба[/i]. Вы можете перезаряжать связанное с этой специализацией оружие за свободное действие. Этот талант можно приобретать несколько раз.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_076]],
        manualEffects = {},
        name = [[БЫСТРАЯ ПЕРЕЗАРЯДКА]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[dexterity]]
            },
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[ranged]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[по два улучшения *Ловкости рук* и *Стрельбы*]],
        sourceOrder = 76,
        summary = [[Вы умеете перезаряжать ваше оружие быстрее, чем многие другие. Выберите специализацию умения Стрельба. Вы можете перезаряжать связанное с этой специализацией оружие за свободное действие. Этот талант можно приобретать…]]
    },
    ["talent_077"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нарративное умение требует сцены/видимости и языка; текущий d100-контекст не управляет коммуникацией.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] по одному улучшению [i]Бдительности (Зрение)[/i] и [i]Языков[/i]

Вы научились анализировать движения губ и распознавать, что говорят люди, без помощи слуха. Даже если вы не слышите человека, вы можете его понимать, «читая» движения губ.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_077]],
        manualEffects = {},
        name = [[ЧТЕНИЕ ПО ГУБАМ]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 1,
                name = [[Зрение]],
                skill = [[awareness]]
            },
            {
                kind = [[skill_advancement]],
                min = 1,
                skill = [[linguistics]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[по одному улучшению *Бдительности (Зрение)* и *Языков*]],
        sourceOrder = 77,
        summary = [[Вы научились анализировать движения губ и распознавать, что говорят люди, без помощи слуха. Даже если вы не слышите человека, вы можете его понимать, «читая» движения губ.]]
    },
    ["talent_078"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет централизованной операции продажи и отдельного события межзаданий для налога.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] по два улучшения [i]Логики (Оценка)[/i] и [i]Взаимопонимания (Торг)[/i]

Вы – лицензированный торговец из экипажа капитана-хартиста с Торгового флота, делец с чёрного рынка или просто достаточно уверенный в себе человек, чтобы выдавать себя за кого-то из них. Исходная цена продажи предметов (стр. 120) возрастает с 50 до 100%. Между заданиями (стр. 228) вас могут посещать представители Администратума или местных одиночек, чтобы собрать налоги или дань.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_078]],
        manualEffects = {},
        name = [[ЗАРЕГИСТРИРОВАННЫЙ ТОРГОВЕЦ]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Оценка]],
                skill = [[logic]]
            },
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Торг]],
                skill = [[rapport]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[по два улучшения *Логики (Оценка)* и *Взаимопонимания (Торг)*]],
        sourceOrder = 78,
        summary = [[Вы – лицензированный торговец из экипажа капитана-хартиста с Торгового флота, делец с чёрного рынка или просто достаточно уверенный в себе человек, чтобы выдавать себя за кого-то из них. Исходная цена продажи предметов…]]
    },
    ["talent_079"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Порог рассчитывается в психической подсистеме Листа 2, отдельный modifier API для таланта отсутствует.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] талант [i]Псайкер[/i]. Этот талант можно взять только при создании персонажа.

Из множества псайкеров, что в Империуме выявляют каждый день, вы были отмечены как тот, кто достоин более высокой судьбы, чем жертвоприношение Золотому трону. Вы прошли испытания, мучения и ритуалы, при воспоминании о которых вас бросает в дрожь – обряды оставили шрамы на вашем теле и душе, но наградили устойчивостью к опасностям Варпа и позволили управлять своими способностями.

Ваш варп-порог равняется вашему удвоенному бонусу Силы воли. Также у вас есть символ, отражающий ваш статус санкционированного.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_079]],
        manualEffects = {},
        name = [[САНКЦИОНИРОВАННЫЙ ПСАЙКЕР]],
        requirements = {
            {
                kind = [[talent]],
                talentId = [[talent_074]]
            },
            {
                kind = [[manual_review]],
                reason = [[creation_only]],
                sourceText = [[Этот талант можно взять только при создании персонажа.]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[талант *Псайкер*. Этот талант можно взять только при создании персонажа.]],
        sourceOrder = 79,
        summary = [[Из множества псайкеров, что в Империуме выявляют каждый день, вы были отмечены как тот, кто достоин более высокой судьбы, чем жертвоприношение Золотому трону. Вы прошли испытания, мучения и ритуалы, при воспоминании о…]]
    },
    ["talent_080"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет выбранной службы и состояния действующей маскировки, которое можно достоверно проверить.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[У вас есть вторая, тайная личность, что позволяет выдавать себя за человека из иной службы. Посоветуйтесь с ведущим и выберите службу и обязанности из [b]главы 3[/b] (или придумайте что-то своё). Пока вы одеты и ведёте себя так, как ожидают от представителя этой службы, вы получаете +1 к [i]влиянию[/i] на неё. Поддержание такого маскарада требует [b]проверок Взаимопонимания (Обман)[/b] при взаимодействии с определёнными членами этой службы.

▎ [b]СПЯЩИЕ ПСАЙКЕРЫ[/b]

▎ Дар псайкера обычно проявляется в юности, но исключения бывают всегда. Так называемые «спящие» псайкеры могут родиться с этой мутацией или мутировать из-за искажающего влияния Варпа. В наши дни гибельное влияние Цикатрикс Маледиктум пробуждает псайкеров в невиданном ранее количестве. Кажется, что псайкером может оказаться кто угодно.

▎ С точки зрения игровой механики, талант [i]Псайкер[/i] можно просто купить. Однако психическое пробуждение означает огромные изменения в персонаже. Если вы хотите взять такой талант, хорошо подумайте. Обратной дороги не будет. Обладатель таланта [i]Псайкер[/i] считается несанкционированным, если не указано обратного. Все несанкционированные должны пройти испытания и подготовку в Адептус Астра Телепатика. Вам придётся сдаться на Чёрные корабли или жить без санкционирования, рискуя навлечь гнев Ордо Еретикус – это нужно обсудить с ведущим и другими игроками. Выбор окажет большое влияние на всю кампанию, а отказ от санкционирования попросту несовместим со многими покровителями – некоторые из них по долгу службы ловят таких колдунов.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_080]],
        manualEffects = {},
        name = [[ВТОРАЯ ЛИЧНОСТЬ]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 80,
        summary = [[У вас есть вторая, тайная личность, что позволяет выдавать себя за человека из иной службы. Посоветуйтесь с ведущим и выберите службу и обязанности из главы 3 (или придумайте что-то своё). Пока вы одеты и ведёте себя…]]
    },
    ["talent_081"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет отдельного action-budget для раунда внезапности в событийном API.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] Ловкость 45, три улучшения [i]Скрытности[/i]

Первый удар – самый страшный. В раунд внезапности вы можете совершить два действия в свой ход.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_081]],
        manualEffects = {},
        name = [[НЕОЖИДАННЫЙ УДАР]],
        requirements = {
            {
                attribute = [[ag]],
                kind = [[attribute]],
                min = 45
            },
            {
                kind = [[skill_advancement]],
                min = 3,
                skill = [[stealth]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[Ловкость 45, три улучшения *Скрытности*]],
        sourceOrder = 81,
        summary = [[Первый удар – самый страшный. В раунд внезапности вы можете совершить два действия в свой ход.]]
    },
    ["talent_082"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нужны конкретная сцена слежки и арбитраж ведущего об очевидных действиях.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] одно улучшение [i]Ориентирования[/i] и [i]Скрытности[/i]

У вас талант незаметно следить за людьми. Когда вы пытаетесь идти за кем-либо, полагаясь на [i]Ориентирование (Следы)[/i], вам не нужно предпринимать проверки [i]Скрытности[/i], чтобы оставаться незаметным (если, конечно, вы не привлечёте к себе внимание крайне очевидным или глупым образом).]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_082]],
        manualEffects = {},
        name = [[ПО ПЯТАМ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 1,
                skill = [[navigation]]
            },
            {
                kind = [[skill_advancement]],
                min = 1,
                skill = [[stealth]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[одно улучшение *Ориентирования* и *Скрытности*]],
        sourceOrder = 82,
        summary = [[У вас талант незаметно следить за людьми. Когда вы пытаетесь идти за кем-либо, полагаясь на Ориентирование (Следы), вам не нужно предпринимать проверки Скрытности, чтобы оставаться незаметным (если, конечно, вы не…]]
    },
    ["talent_083"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Выход из боя и ответная атака выполняются в боевом потоке Листа 2, не в d100-модификаторе Листа 1.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Рефлексов[/i]

Вы умеете не подставляться под удары, и поймать вас непросто. Когда вы выходите из [i]схватки[/i] (см. стр. 212), а противник пытается атаковать вас, его проверка бросается с [i]помехой[/i]. Вы можете приобрести этот талант ещё раз – в таком случае вы сможете совершать [i]Выход из боя[/i] за свободное действие.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_083]],
        manualEffects = {},
        name = [[ОТСКОК]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[reflexes]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Рефлексов*]],
        sourceOrder = 83,
        summary = [[Вы умеете не подставляться под удары, и поймать вас непросто. Когда вы выходите из схватки (см. стр. 212), а противник пытается атаковать вас, его проверка бросается с помехой. Вы можете приобрести этот талант ещё раз –…]]
    },
    ["talent_084"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нужны выбор группы и очередь действий с защитой от повторного использования в раунде.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] четыре улучшения [i]Командования (Лидерство)[/i]

Вы знаете, как воспользоваться преимуществом, когда оно у вас есть, и умеете отдавать чёткие приказы. Вы можете потратить [i]действие[/i] на руководство соратниками. Выберите количество союзников, равное текущему показателю [i]превосходства[/i]. Каждый может немедленно совершить [i]движение[/i] или [i]действие[/i] (это действие нельзя тратить на применение таланта [i]Превосходный командир[/i], если у него такой тоже есть). Каждый персонаж может получать преимущество от этого таланта раз за раунд.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_084]],
        manualEffects = {},
        name = [[ПРЕВОСХОДНЫЙ КОМАНДИР]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 4,
                name = [[Лидерство]],
                skill = [[presence]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[четыре улучшения *Командования (Лидерство)*]],
        sourceOrder = 84,
        summary = [[Вы знаете, как воспользоваться преимуществом, когда оно у вас есть, и умеете отдавать чёткие приказы. Вы можете потратить действие на руководство соратниками. Выберите количество союзников, равное текущему показателю…]]
    },
    ["talent_085"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет мультицелевого противопоставления и условного применения состояния на интервал до хода стрелка.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Стрельбы[/i]

Вы знаете, как обрушить на врагов настоящий огненный шквал. Когда вы стреляете [i]длинной очередью[/i] (см. стр. 125), вы можете попытаться подавить врагов огнём вместо того, чтобы наносить урон. Ваши цели должны будут пройти проверку [i]Дисциплины (Самообладание)[/i] против вашей проверки [i]Стрельбы[/i]. Если вы победите, враги получают состояние [i]Обездвиживание[/i] до начала вашего следующего хода.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_085]],
        manualEffects = {},
        name = [[ОГОНЬ НА ПОДАВЛЕНИЕ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 2,
                skill = [[ranged]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Стрельбы*]],
        sourceOrder = 85,
        summary = [[Вы знаете, как обрушить на врагов настоящий огненный шквал. Когда вы стреляете длинной очередью (см. стр. 125), вы можете попытаться подавить врагов огнём вместо того, чтобы наносить урон. Ваши цели должны будут пройти…]]
    },
    ["talent_086"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Требуются состояние персонажа, контроль перемещений и счётчик бесплатного подъёма на ход.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] по одному улучшению в [i]Атлетике[/i], [i]Стойкости[/i] и [i]Рефлексах[/i]

Вы всегда твёрдо держитесь на ногах. Если у вас есть хоть одно очко [i]превосходства[/i], ваша скорость становится [i]быстрой[/i]. Кроме того, вы получаете [i]преимущество[/i] в проверках, призванных сопротивляться состоянию [i]Сбит с ног[/i] или сбросить его. Один раз за ход, будучи [i]сбитым с ног[/i], вы можете встать за свободное действие (если только не [i]Обездвижены[/i]). Также вы получаете [i]преимущество[/i] на проверки, предпринятые, чтобы не дать противнику сдвинуть вас с места против вашей воли.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_086]],
        manualEffects = {},
        name = [[НЕЗЫБЛЕМЫЙ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 1,
                skill = [[athletics]]
            },
            {
                kind = [[skill_advancement]],
                min = 1,
                skill = [[fortitude]]
            },
            {
                kind = [[skill_advancement]],
                min = 1,
                skill = [[reflexes]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[по одному улучшению в *Атлетике*, *Стойкости* и *Рефлексах*]],
        sourceOrder = 86,
        summary = [[Вы всегда твёрдо держитесь на ногах. Если у вас есть хоть одно очко превосходства, ваша скорость становится быстрой. Кроме того, вы получаете преимущество в проверках, призванных сопротивляться состоянию Сбит с ног или…]]
    },
    ["talent_087"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Действие укрытия и стоимость действия находятся в подсистеме боевых команд Листа 2.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] по одному улучшению [i]Атлетики[/i] и [i]Дисциплины[/i]

Вы умеете двигаться с таким расчётом, чтобы всегда оставаться в укрытии. Вы можете предпринимать действие [i]В укрытие![/i] (см. стр. 210) в качестве свободного.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_087]],
        manualEffects = {},
        name = [[ТАКТИЧЕСКОЕ ПЕРЕДВИЖЕНИЕ]],
        requirements = {
            {
                kind = [[skill_advancement]],
                min = 1,
                skill = [[athletics]]
            },
            {
                kind = [[skill_advancement]],
                min = 1,
                skill = [[discipline]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[по одному улучшению *Атлетики* и *Дисциплины*]],
        sourceOrder = 87,
        summary = [[Вы умеете двигаться с таким расчётом, чтобы всегда оставаться в укрытии. Вы можете предпринимать действие В укрытие! (см. стр. 210) в качестве свободного.]]
    },
    ["talent_088"] = {
        aliases = {},
        automationNote = [[Каталожная модель effects остаётся ручной; событийная реакция PF132 обрабатывается отдельно: средняя (+0) проверка Стойкости (Неустанность), режим off / auto / ask.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[Вас непросто вывести из строя. Всякий раз, когда вы получаете состояние [i]Оглушение[/i], вы можете пройти [b]среднюю (+0) проверку Стойкости (Неустанность)[/b], чтобы сбросить это состояние.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_088]],
        manualEffects = {},
        name = [[ЖИВУЧИЙ]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 88,
        summary = [[Вас непросто вывести из строя. Всякий раз, когда вы получаете состояние Оглушение, вы можете пройти среднюю (+0) проверку Стойкости (Неустанность), чтобы сбросить это состояние.]]
    },
    ["talent_089"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Требуется изменение профиля оружия и несколько альтернатив обработки атаки/урона/состояния.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] два улучшения [i]Боя (Двуручное оружие)[/i]

Вы отрабатывали размашистые удары могучим двуручным оружием, которыми можно косить по нескольку врагов за раз. Если вы сражаетесь холодным оружием со свойством [i]Двуручное[/i], оно также получает свойство [i]Разлёт[/i] (см. стр. 125). Атаки, что вы совершаете этим оружием, не попадают по вам.

Этот талант можно приобретать несколько раз. На второй и третий раз выберите один пункт из нижеперечисленных:

• [b]Жестокий удар:[/b] если вы сражаетесь оружием со свойством [i]Двуручное[/i], оно также получает свойство [i]Разрывающее[/i] (+1) (см. стр. 125).

• [b]Сбивающий удар:[/b] если вы сражаетесь оружием со свойством [i]Двуручное[/i] и бьёте цель в ногу, то можете нанести половину обычного урона, но заставить врага пройти [b]сложную (-20) проверку Рефлексов[/b] или быть [i]сбитым с ног[/i].]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_089]],
        manualEffects = {},
        name = [[ШИРОКИЙ ЗАМАХ]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 2,
                name = [[Двуручное оружие]],
                skill = [[melee]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[два улучшения *Боя (Двуручное оружие)*]],
        sourceOrder = 89,
        summary = [[Вы отрабатывали размашистые удары могучим двуручным оружием, которыми можно косить по нескольку врагов за раз. Если вы сражаетесь холодным оружием со свойством Двуручное, оно также получает свойство Разлёт (см. стр.…]]
    },
    ["talent_090"] = {
        aliases = {},
        automationNote = [[Эффект остаётся ручным: проверка Leadership −20 должна произойти до уменьшения группового превосходства; нет party-wide реестра владельцев и безопасного асинхронного pre-decrement hook.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] три улучшения в [i]Командовании (Лидерство)[/i]

Ваше присутствие наполняет сердца соратников храбростью даже в самых отчаянных обстоятельствах и на грани неминуемого поражения. Всякий раз, когда вы теряете очки [i]превосходства[/i], вы предпринимаете [b]сложную (-20) проверку Командования (Лидерства)[/b]. В случае успеха очки не теряются.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_090]],
        manualEffects = {},
        name = [[ЗАРАЗИТЕЛЬНАЯ ОТВАГА]],
        requirements = {
            {
                kind = [[specialization_advancement]],
                min = 3,
                name = [[Лидерство]],
                skill = [[presence]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[три улучшения в *Командовании (Лидерство)*]],
        sourceOrder = 90,
        summary = [[Ваше присутствие наполняет сердца соратников храбростью даже в самых отчаянных обстоятельствах и на грани неминуемого поражения. Всякий раз, когда вы теряете очки превосходства, вы предпринимаете сложную (-20) проверку…]]
    },
    ["talent_091"] = {
        aliases = {},
        automationNote = [[Боевая ветка превосходства при критической ране/поражении владельца автоматизирована напрямую в IMCombat через read-only API Sheet 1. Каталожная декларативная автоматизация не поддерживает этот тип события; сюжетные эффекты толпы и социальные штрафы остаются ручными.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[[b]Требования:[/b] никаких улучшений [i]Командования[/i] или специализаций [i]Командования[/i] (исключение – те, что получены из таблицы [b]случайных талантов[/b]).

Вас никто не замечает – для всех вы просто ещё один человек в бесконечных толпах имперских подданных, не имеющий высокого положения и недостойный внимания.

Имея нужную одежду, вы можете легко смешаться с толпой в Империуме безо всяких проверок – например, можете полировать статую в соборе или прислуживать на светском вечере, будто это ваша работа. Влиятельные люди часто игнорируют вас, если только к вам не привлечь внимания. Этот талант можно использовать, чтобы подслушивать чужие разговоры, но он навязывает [i]помеху[/i] в проверках [i]Командования[/i] и [i]Взаимопонимания[/i], предпринятых против высокопоставленных людей. Кроме того, группа не теряет очков [i]превосходства[/i], когда вы получаете критическую рану или погибаете.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_091]],
        manualEffects = {
            [[Смешение с толпой при подходящей одежде и обстоятельствах — решение ведущего.]],
            [[Помеха проверкам Командования и Взаимопонимания против высокопоставленных людей — определяется ведущим.]]
        },
        name = [[НЕПРИМЕЧАТЕЛЬНЫЙ]],
        requirements = {
            {
                kind = [[manual_review]],
                reason = [[no_command_advancements_with_exception]],
                sourceText = [[Никаких улучшений Командования или специализаций Командования, кроме полученных из таблицы случайных талантов; происхождение улучшений не хранится в листе.]]
            }
        },
        requirementsDeclared = true,
        requirementsText = [[никаких улучшений *Командования* или специализаций *Командования* (исключение – те, что получены из таблицы **случайных талантов**).]],
        sourceOrder = 91,
        summary = [[Вас никто не замечает – для всех вы просто ещё один человек в бесконечных толпах имперских подданных, не имеющий высокого положения и недостойный внимания.]]
    },
    ["talent_092"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нет подтверждённого признака невесомости и выбранного варианта/статуса таланта цели в контексте.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[Вы опытный пустоплаватель и почти не страдаете от пустотной болезни, вызванной движением корабля. Вы не получаете [i]помех[/i], вызванных пустотой (например, невесомостью или качкой).

Этот талант можно покупать несколько раз. Всякий раз после первого выберите одно:

• [b]Контроль высоты:[/b] вы научились двигаться в пустоте, отталкиваясь от поверхностей. В невесомости ваша скорость становится [i]быстрой[/i].

• [b]Пустотный боец:[/b] у вас есть опыт боёв в пустоте. Вы получаете [i]преимущество[/i], когда совершаете атаки в ближнем бою против персонажей, что не имеют таланта [i]Походка пустохода[/i].]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_092]],
        manualEffects = {},
        name = [[ПОХОДКА ПУСТОХОДА]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 92,
        summary = [[Вы опытный пустоплаватель и почти не страдаете от пустотной болезни, вызванной движением корабля. Вы не получаете помех, вызванных пустотой (например, невесомостью или качкой).]]
    },
    ["talent_093"] = {
        aliases = {},
        automationNote = [[Игровой эффект не автоматизирован: Нужен одноразовый реестр использования по миссии и транзакция выдачи предмета/списания валюты.]],
        automationStatus = [[manual]],
        conditions = {},
        description = [[Вы привыкли брать с собой всё, что может помочь на задании. Один раз за задание вы можете достать из рюкзака, карманов или сумки нужный вам предмет. Он должен иметь вес 0, а у персонажа должна была быть логичная возможность его достать. Это может быть фотовизор, который понадобился, чтобы исследовать подземные храмовые склепы, или комбинструмент, что поможет починить сломанный когитатор, таящий важные улики. Применив этот талант, вычтите цену «найденного» в карманах предмета из ваших финансов – вы ведь потратили их, чтобы купить эту штуку.]],
        detachedBlocks = {},
        effects = {},
        id = [[talent_093]],
        manualEffects = {},
        name = [[ХОРОШАЯ ПОДГОТОВКА]],
        requirements = {},
        requirementsDeclared = false,
        requirementsText = [[]],
        sourceOrder = 93,
        summary = [[Вы привыкли брать с собой всё, что может помочь на задании. Один раз за задание вы можете достать из рюкзака, карманов или сумки нужный вам предмет. Он должен иметь вес 0, а у персонажа должна была быть логичная…]]
    }
}
-- END GENERATED IMTALENT DATABASE

-- BEGIN SUPPLEMENT TALENT DATABASE
-- Дополнительные каталоги имеют собственные идентификаторы и источники.
IMTalent.supplementDB = {INQ = {
["inq_talent_01"]={["id"]="inq_talent_01",["name"]="ПОДМАСТЕРЬЕ АМАЛАТИАНИНА",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=1,["requirementsText"]="два улучшения Взаимопонимания.",["requirementsDeclared"]=true,["requirements"]={{["kind"]="skill_advancement",["skill"]="rapport",["min"]=2}},["aliases"]={},["conditions"]={},["effects"]={{["kind"]="sl_adjustment",["value"]=1,["stacking"]="sum",["situational"]=true,["displayLabel"]="Мне не отказывают — проверка помощи именем Инквизиции · +1 КУ",["conditions"]={{["field"]="skill",["oneOf"]={"rapport"}}}},{["kind"]="sl_adjustment",["value"]=1,["stacking"]="sum",["situational"]=true,["displayLabel"]="Цензура — проверка сокрытия сведений властями · +1 КУ",["conditions"]={}}},["manualEffects"]={"Контекст, ступени таланта и прочие эффекты проверяет ведущий."},["automationStatus"]="partial",["automationNote"]="Бонус применяется после подтверждения подходящей ситуации и выбранной ступени таланта.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nТребования: два улучшения Взаимопонимания.\nПоследователи амалатианской философии верят, что Империум крепнет, когда его службы работают вместе. Вместо того чтобы требовать покорности или принуждать к содействию, вы привыкли убеждать и договариваться о взаимопомощи. Отыграв любое положительное взаимодействие с представителем другой имперской службы, вы можете потратить очко судьбы, чтобы пройти проверку Взаимопонимания (её сложность определяет ведущий). В случае успеха этот представитель становится вашим контактом.\n\nЭтот талант можно приобретать несколько раз. Всякий раз, после первого, выберите один вариант:\n\n- Мне не отказывают. Когда вы требуете помощи именем Инквизиции (см. стр. 98), вы получаете +1 успех в проверке Взаимопонимания, предпринятой, чтобы найти того, кто может вам помочь, а также +1 успех в проверке Взаимопонимания, призванной добиться этой помощи.\n- Дух сотрудничества. Один раз за задание, когда вы теряете влияние на правоверную службу Империума, вы можете пройти проверку Взаимопонимания, чтобы уладить проблему и предотвратить потерю влияния. Насколько это будет тяжело и какую сложность получит эта проверка — решать ведущему. В случае успеха потери влияния на эту правоверную службу падают на 1 до минимума потерь в 1.\n- Цензура. Вы получаете +1 успех на все проверки, предпринятые, чтобы убедить или вынудить местные власти скрыть сведения, подавить средства связи или остановить расследование, которые могут раскрыть вашу личность и личности ваших товарищей-аколитов.",["summary"]="Последователи амалатианской философии верят, что Империум крепнет, когда его службы работают вместе. Вместо того чтобы требовать покорности или принуждать к содействию, вы привыкли убеждать и договариваться о в…"},
["inq_talent_02"]={["id"]="inq_talent_02",["name"]="ЗАЩИТНИК ЗАКОНА",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=2,["requirementsText"]="",["requirementsDeclared"]=false,["requirements"]={},["aliases"]={},["conditions"]={},["effects"]={{["kind"]="sl_adjustment",["value"]=2,["stacking"]="sum",["situational"]=true,["displayLabel"]="Имперский закон — законы и процедуры · +2 КУ",["conditions"]={{["field"]="skill",["oneOf"]={"lore"}}}},{["kind"]="sl_adjustment",["value"]=2,["stacking"]="sum",["situational"]=true,["displayLabel"]="Правосудие — допрос или запугивание с угрозой законных последствий · +2 КУ",["conditions"]={{["field"]="skill",["oneOf"]={"presence"}}}}},["manualEffects"]={"Контекст, ступени таланта и прочие эффекты проверяет ведущий."},["automationStatus"]="partial",["automationNote"]="Бонус применяется после подтверждения подходящей ситуации и выбранной ступени таланта.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nВы тщательно изучали и запоминали Лекс Империалис — запутанный свод законов, по которому живёт Империум. Этот талант можно приобретать несколько раз. Всякий раз выбирайте один вариант:\n\n- Имперский закон. Вы получаете +2 успеха в проверках Знаний, предпринятых, чтобы вспомнить законы и юридические процедуры.\n- Правосудие. Вы получаете +2 успеха в проверках Командования (Допрос и Запугивание), предпринятых, чтобы допросить или запугать человека, который может бояться законных последствий.\n- Силовик. Вы получаете +2 к проверкам Взаимопонимания, когда сотрудничаете с силовиками, вигилами или Адептус Арбитрес или просите их о помощи.",["summary"]="Вы тщательно изучали и запоминали Лекс Империалис — запутанный свод законов, по которому живёт Империум. Этот талант можно приобретать несколько раз. Всякий раз выбирайте один вариант:"},
["inq_talent_03"]={["id"]="inq_talent_03",["name"]="БАЛЛИСТИЧЕСКАЯ ЭКСПЕРТИЗА",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=3,["requirementsText"]="по одному улучшению в Логике (Следствие) и Стрельбе.",["requirementsDeclared"]=true,["requirements"]={{["kind"]="specialization_advancement",["skill"]="logic",["min"]=1,["name"]="Следствие"},{["kind"]="skill_advancement",["skill"]="ranged",["min"]=1}},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nТребования: по одному улучшению в Логике (Следствие) и Стрельбе.\nБлагодаря опыту и тщательной подготовке вы научились определять оружие по оставляемым им отметинам, следам от пуль, гильзам и осколкам. Когда вы изучаете какое-то место и собираете сведения, применяя Логику (Следствие), вы дополнительно узнаёте, какое стрелковое оружие и какие боеприпасы здесь применялись. Набрав особенно много успехов, вы можете даже узнать, насколько хорошо был подготовлен и профессионален этот стрелок.",["summary"]="Благодаря опыту и тщательной подготовке вы научились определять оружие по оставляемым им отметинам, следам от пуль, гильзам и осколкам. Когда вы изучаете какое-то место и собираете сведения, применяя Логику (Сл…"},
["inq_talent_04"]={["id"]="inq_talent_04",["name"]="Я ТРЕБУЮ СОДЕЙСТВИЯ!",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=4,["requirementsText"]="два улучшения Командования (Запугивание).",["requirementsDeclared"]=true,["requirements"]={{["kind"]="specialization_advancement",["skill"]="presence",["min"]=2,["name"]="Запугивание"}},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nТребования: два улучшения Командования (Запугивание).\nТориане и монодоминанты нередко используют свою огромную власть, чтобы добиться содействия от имперских структур. Применяя свои полномочия, вы можете понизить секретность на 1, чтобы получить преимущество в проверке Командования (Допроса и Запугивания). Также вы можете понизить уровень секретности на 1, чтобы получить +3 успеха к любой проверке Взаимопонимания, что использует влияние.",["summary"]="Ториане и монодоминанты нередко используют свою огромную власть, чтобы добиться содействия от имперских структур. Применяя свои полномочия, вы можете понизить секретность на 1, чтобы получить преимущество в про…"},
["inq_talent_05"]={["id"]="inq_talent_05",["name"]="АГЕНТ-ОДИНОЧКА",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=5,["requirementsText"]="по два улучшения во Взаимопонимании и Командовании.",["requirementsDeclared"]=true,["requirements"]={{["kind"]="skill_advancement",["skill"]="rapport",["min"]=2},{["kind"]="skill_advancement",["skill"]="presence",["min"]=2}},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nТребования: по два улучшения во Взаимопонимании и Командовании.\nВ охоте на врагов Империума Инквизиция использует множество методов. Хотя сторонники разных убеждений придерживаются разных путей, хитрость, обман и тайное проникновение часто позволяют аколитам уничтожать скверну изнутри. Когда секретность команды находится на уровне Подозрения или Уверенность (7–2) или ещё ниже, вы можете потратить очко судьбы, чтобы лично ваша секретность на один день перешла на уровень Инкогнито. Ведущий применяет положительные и отрицательные эффекты такого статуса только для вас в течение одного дня. Помните, что понижение секретности, которое могут вызвать ваши действия, влияет на общую секретность.",["summary"]="В охоте на врагов Империума Инквизиция использует множество методов. Хотя сторонники разных убеждений придерживаются разных путей, хитрость, обман и тайное проникновение часто позволяют аколитам уничтожать скве…"},
["inq_talent_06"]={["id"]="inq_talent_06",["name"]="ДАР ОБВИНИТЕЛЯ",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=6,["requirementsText"]="Сила воли 40, талант Псайкер (стр. 114 основной книги правил) или «Смерть ведьме!» (стр. 104 основной книги правил).",["requirementsDeclared"]=true,["requirements"]={{["kind"]="attribute",["attribute"]="wil",["min"]=40},{["kind"]="manual_review",["sourceText"]="Сила воли 40, талант Псайкер (стр. 114 основной книги правил) или «Смерть ведьме!» (стр. 104 основной книги правил).",["reason"]="Требования дополнительной книги проверяются вручную."}},["aliases"]={},["conditions"]={},["effects"]={{["kind"]="advantage",["value"]=1,["stacking"]="sum",["situational"]=true,["displayLabel"]="Дар обвинителя — отвержение ведьмовства · +1 преимущество",["conditions"]={}}},["manualEffects"]={"Контекст, ступени таланта и прочие эффекты проверяет ведущий."},["automationStatus"]="partial",["automationNote"]="Бонус применяется после подтверждения подходящей ситуации и выбранной ступени таланта.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nТребования: Сила воли 40, талант Псайкер (стр. 114 основной книги правил) или «Смерть ведьме!» (стр. 104 основной книги правил).\nПод руководством одобренного Инквизицией наставника-псайкера вы прошли тяжёлые и опасные тренировки, что развили вашу психическую стойкость. Теперь вы можете противостоять более сильным проявлениям Варпа на большем расстоянии.\n\nВы получаете преимущество, когда противостоите псайкерам по правилу отвержения ведьмовства (стр. 163 основной книги правил). Этот талант можно приобретать несколько раз. Приобретая этот талант во второй раз, вы научитесь противостоять вражеским психосилам по правилу отвержения ведьмовства на средней дистанции, а приобретая в третий — на дальней.",["summary"]="Под руководством одобренного Инквизицией наставника-псайкера вы прошли тяжёлые и опасные тренировки, что развили вашу психическую стойкость. Теперь вы можете противостоять более сильным проявлениям Варпа на бол…"},
["inq_talent_07"]={["id"]="inq_talent_07",["name"]="СВОЙ СРЕДИ ЧУЖИХ",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=7,["requirementsText"]="по два улучшения в Дисциплине и Взаимопонимании.",["requirementsDeclared"]=true,["requirements"]={{["kind"]="skill_advancement",["skill"]="discipline",["min"]=2},{["kind"]="skill_advancement",["skill"]="rapport",["min"]=2}},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nТребования: по два улучшения в Дисциплине и Взаимопонимании.\nБлагодаря сочетанию особой подготовки и гипновнушению вы можете внедряться в различные культы и организации и действовать на благо Инквизиции. Этот талант можно приобретать несколько раз, всякий раз выбирая один из вариантов ниже и получая два очка порчи.\n\n- Еретех. Вы маскируетесь под еретеха и даже добыли себе аугметический протез, что выглядит настоящим, пока его не изучит член культа Механикус или обладатель сопоставимых знаний. С помощью мемкодирования в ваш разум вложены технические тайны, что приносит вам +2 успеха в проверках Техники.\n- Аристократ. Психолингвистические и меметические процедуры позволяют вам помнить и быстро вспоминать имена и подробности, необходимые при общении с патрициями, могущественными торговыми гильдиями и высшей прослойкой всех имперских сословий. Вы получаете +2 успеха в проверках Взаимопонимания, когда общаетесь с теми, о ком хорошо осведомлены.\n- Гедонист. Хирургические операции и биологическая обработка сделали вас устойчивым ко множеству наркотиков и токсинов, что очень кстати при внедрении в культ наслаждений или чумную секту. Вы получаете преимущество в проверках, предпринятых, чтобы сопротивляться интоксикации, ядам, наркотикам, а также при контакте с переносчиками болезней.\n- Осквернённый. Протезы и плоды временных хирургических операций позволяют вам маскироваться под обладателя меток Хаоса — например, покрывая тело нечестивыми символами Великого врага или маскируясь под мутанта, чьё тело искажено Хаосом. Вы можете достойно замаскироваться для того, чтобы проникнуть в ряды культа, поклоняющегося Губительным силам.",["summary"]="Благодаря сочетанию особой подготовки и гипновнушению вы можете внедряться в различные культы и организации и действовать на благо Инквизиции. Этот талант можно приобретать несколько раз, всякий раз выбирая оди…"},
["inq_talent_08"]={["id"]="inq_talent_08",["name"]="РАСШИФРОВЩИК",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=8,["requirementsText"]="по два улучшения в Языках (Шифры) и Логике.",["requirementsDeclared"]=true,["requirements"]={{["kind"]="specialization_advancement",["skill"]="linguistics",["min"]=2,["name"]="Шифры"},{["kind"]="skill_advancement",["skill"]="logic",["min"]=2}},["aliases"]={},["conditions"]={},["effects"]={{["kind"]="advantage",["value"]=1,["stacking"]="sum",["situational"]=true,["displayLabel"]="Расшифровщик — распознавание или взлом кодов · +1 преимущество",["conditions"]={}}},["manualEffects"]={"Контекст, ступени таланта и прочие эффекты проверяет ведущий."},["automationStatus"]="partial",["automationNote"]="Бонус применяется после подтверждения подходящей ситуации и выбранной ступени таланта.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nТребования: по два улучшения в Языках (Шифры) и Логике.\nВсеобъемлющее изучение и перебор вариантов помогают вам с удивительной лёгкостью раскалывать шифры, коды и другие значащие наборы символов. Некоторые культы используют тайные имена, другие — помечают здания и участки улья скрытыми знаками, третьи передают друг другу зашифрованные послания. Вы получаете преимущество в проверках, призванных узнать или взломать такие отметки, символы или тайные коды.",["summary"]="Всеобъемлющее изучение и перебор вариантов помогают вам с удивительной лёгкостью раскалывать шифры, коды и другие значащие наборы символов. Некоторые культы используют тайные имена, другие — помечают здания и у…"},
["inq_talent_09"]={["id"]="inq_talent_09",["name"]="СВЯЗЬ С ФАМИЛЬЯРОМ",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=9,["requirementsText"]="",["requirementsDeclared"]=false,["requirements"]={},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nВы обладаете достаточными знаниями и подготовкой, чтобы получить фамильяра (см. стр. 100). Когда вы приобретаете этот талант в первый раз, вы можете установить связь с обычным фамильяром (но самого фамильяра ещё предстоит найти или купить). Этот талант можно приобретать несколько раз. Приобретая его во второй раз, вы можете выбрать возможность управлять киберфамильярами или псайбер-фамильярами, а приобретая в третий раз — освоить последний оставшийся тип. Вы можете приобрести любого фамильяра, с которым умеете работать благодаря этому таланту. Если фамильяр принадлежит сразу к нескольким типам, вы должны уметь обращаться со всеми.",["summary"]="Вы обладаете достаточными знаниями и подготовкой, чтобы получить фамильяра (см. стр. 100). Когда вы приобретаете этот талант в первый раз, вы можете установить связь с обычным фамильяром (но самого фамильяра ещ…"},
["inq_talent_10"]={["id"]="inq_talent_10",["name"]="ЧУТЬЁ ДЕТЕКТИВА",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=10,["requirementsText"]="два улучшения Логики (Следствие).",["requirementsDeclared"]=true,["requirements"]={{["kind"]="specialization_advancement",["skill"]="logic",["min"]=2,["name"]="Следствие"}},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nТребования: два улучшения Логики (Следствие).\nБлагодаря наставнику или личному опыту вы научились доверять инстинктам — порой они приводят вас к уликам, которые иначе было бы легко пропустить. Ведя следствие или исследование, вы можете потратить очко судьбы, чтобы получить от ведущего подсказку о том, куда идти дальше, как могут быть связаны улики или с кем стоит поговорить. Такая «помощь свыше» принимает форму удачной догадки, что может привести вас к новым сведениям.",["summary"]="Благодаря наставнику или личному опыту вы научились доверять инстинктам — порой они приводят вас к уликам, которые иначе было бы легко пропустить. Ведя следствие или исследование, вы можете потратить очко судьб…"},
["inq_talent_11"]={["id"]="inq_talent_11",["name"]="НЕИЗМЕННАЯ ПОДОЗРИТЕЛЬНОСТЬ",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=11,["requirementsText"]="по два улучшения в Бдительности и Чутье.",["requirementsDeclared"]=true,["requirements"]={{["kind"]="skill_advancement",["skill"]="awareness",["min"]=2},{["kind"]="skill_advancement",["skill"]="intuition",["min"]=2}},["aliases"]={},["conditions"]={},["effects"]={{["kind"]="sl_adjustment",["value"]=1,["stacking"]="sum",["situational"]=true,["displayLabel"]="Неизменная подозрительность — против ксеносов или существ Хаоса · +1 КУ",["conditions"]={{["field"]="skill",["oneOf"]={"awareness","intuition"}}}}},["manualEffects"]={"Контекст, ступени таланта и прочие эффекты проверяет ведущий."},["automationStatus"]="partial",["automationNote"]="Бонус применяется после подтверждения подходящей ситуации и выбранной ступени таланта.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nТребования: по два улучшения в Бдительности и Чутье.\nСочетание психической закалки, непоколебимой верности Богу-Императору и горького опыта вынуждает вас подозревать всех и вся и везде видеть происки ксеносов и сил Хаоса. Двуличие и продажность — их вторая натура, а вы привыкли всегда быть настороже и ждать предательства. Вы получаете +1 успех к проверкам Бдительности и Чутья, предпринятых против ксеносов и связанных с Хаосом существ, таких как культисты, мутанты и демоны.",["summary"]="Сочетание психической закалки, непоколебимой верности Богу-Императору и горького опыта вынуждает вас подозревать всех и вся и везде видеть происки ксеносов и сил Хаоса. Двуличие и продажность — их вторая натура…"},
["inq_talent_12"]={["id"]="inq_talent_12",["name"]="ВООДУШЕВЛЯЮЩЕЕ ОТВРАЩЕНИЕ",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=12,["requirementsText"]="три улучшения Дисциплины.",["requirementsDeclared"]=true,["requirements"]={{["kind"]="skill_advancement",["skill"]="discipline",["min"]=3}},["aliases"]={},["conditions"]={},["effects"]={{["kind"]="advantage",["value"]=1,["stacking"]="sum",["situational"]=false,["displayLabel"]="Воодушевляющее отвращение — сопротивление порче · +1 преимущество",["conditions"]={{["field"]="skill",["oneOf"]={"fortitude","discipline"}},{["field"]="corruptionResistance",["equals"]=true}}}},["manualEffects"]={"Проверку Порчи, начатую вне штатного меню, игрок может провести с ручным преимуществом."},["automationStatus"]="partial",["automationNote"]="Преимущество применяется в проверках Порчи из штатного меню согласно режиму автоматизации талантов.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nТребования: три улучшения Дисциплины.\nБлагодаря психической обработке и ритуальному меметическому вложению литургий и праведных гимнов ваши разум и душа стали устойчивее к разлагающему влиянию. Вы так закалены верой, что столкновения со скверной лишь вдохновляют вас сражаться ещё яростнее. Вы получаете преимущество в проверках Стойкости и Дисциплины, предпринимаемых для сопротивления порче.",["summary"]="Благодаря психической обработке и ритуальному меметическому вложению литургий и праведных гимнов ваши разум и душа стали устойчивее к разлагающему влиянию. Вы так закалены верой, что столкновения со скверной ли…"},
["inq_talent_13"]={["id"]="inq_talent_13",["name"]="ПРОДУМАННАЯ ЛОЖЬ",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=13,["requirementsText"]="два улучшения Логики.",["requirementsDeclared"]=true,["requirements"]={{["kind"]="skill_advancement",["skill"]="logic",["min"]=2}},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nТребования: два улучшения Логики.\nГотовясь к заданию, ожидая нужного мига или даже в краткие минуты отдыха вы оттачиваете искусство продуманной лжи. Вы можете чертить настоящие схемы ваших шпионских легенд и продумывать версии лжи на любой случай. Когда вы предпринимаете проверку Взаимопонимания (Обмана), то можете потратить очко судьбы, чтобы использовать Интеллект, а не Товарищество.",["summary"]="Готовясь к заданию, ожидая нужного мига или даже в краткие минуты отдыха вы оттачиваете искусство продуманной лжи. Вы можете чертить настоящие схемы ваших шпионских легенд и продумывать версии лжи на любой случ…"},
["inq_talent_14"]={["id"]="inq_talent_14",["name"]="МНОГОЛИКИЙ",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=14,["requirementsText"]="одно улучшение Скрытности; одно улучшение Скрытности (Перевоплощение) или Ловкости рук (И никакого мошенничества).",["requirementsDeclared"]=true,["requirements"]={{["kind"]="skill_advancement",["skill"]="stealth",["min"]=1},{["kind"]="any_of",["options"]={{["kind"]="specialization_advancement",["skill"]="stealth",["min"]=1,["name"]="Перевоплощение"},{["kind"]="specialization_advancement",["skill"]="dexterity",["min"]=1,["name"]="И никакого мошенничества"}}}},["aliases"]={},["conditions"]={},["effects"]={{["kind"]="advantage",["value"]=1,["stacking"]="sum",["situational"]=true,["displayLabel"]="Многоликий — маскировка или создание личности · +1 преимущество",["conditions"]={}}},["manualEffects"]={"Контекст, ступени таланта и прочие эффекты проверяет ведущий."},["automationStatus"]="partial",["automationNote"]="Бонус применяется после подтверждения подходящей ситуации и выбранной ступени таланта.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nТребования: одно улучшение Скрытности; одно улучшение Скрытности (Перевоплощение) или Ловкости рук (И никакого мошенничества).\nВы умеете создавать фальшивые личности и маскироваться. Вы получаете преимущество на все проверки, предпринимаемые для того, чтобы применить набор для маскировки или создать новую личность.\n\nЭтот талант можно приобрести несколько раз. Всякий раз, кроме первого, выбирайте один пункт:\n\n- Козёл отпущения. Вы можете «убить» одну из своих личностей, пожертвовав ей, чтобы снизить потери секретности на одно очко. Это не снимает все подозрения, ведь «покойный» был виновен, а значит враги могут всё ещё быть встревожены.\n- Разоблачение. Потратив реакцию перед началом боя, вы можете драматично снять фальшивую личину (полагаясь на эффект неожиданности или раскрывая себя как агента Инквизиции), чтобы враги оказались захвачены внезапностью (стр. 199 основной книги правил).",["summary"]="Вы умеете создавать фальшивые личности и маскироваться. Вы получаете преимущество на все проверки, предпринимаемые для того, чтобы применить набор для маскировки или создать новую личность."},
["inq_talent_15"]={["id"]="inq_talent_15",["name"]="ЦИФРОВОЙ АВГУР",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=15,["requirementsText"]="три улучшения Безопасности (Техника).",["requirementsDeclared"]=true,["requirements"]={{["kind"]="specialization_advancement",["skill"]="tech",["min"]=3,["name"]="Безопасность"}},["aliases"]={},["conditions"]={},["effects"]={{["kind"]="advantage",["value"]=1,["stacking"]="sum",["situational"]=true,["displayLabel"]="Цифровой авгур — системы безопасности · +1 преимущество",["conditions"]={}}},["manualEffects"]={"Контекст, ступени таланта и прочие эффекты проверяет ведущий."},["automationStatus"]="partial",["automationNote"]="Бонус применяется после подтверждения подходящей ситуации и выбранной ступени таланта.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nТребования: три улучшения Безопасности (Техника).\nПройдя формальную подготовку или прибегнув к методу проб и ошибок, вы научились работать с системами безопасности и их машинными духами. Вы получаете преимущество на все проверки, предпринятые, чтобы определить системы защиты и понять, на что они способны, а также на все тесты, предпринятые для того, чтобы взаимодействовать с этими системами, обойти их, вывести из строя или выудить из них больше информации. Этот талант можно приобретать несколько раз. Приобретая его во второй раз, вы получаете следующее преимущество:\n\nВыходя из системы защиты или управления, к которой вы получали доступ, вы можете пройти проверку Техники (Безопасность), чтобы стереть все свидетельства ваших действий, очистить журналы доступа и коды безопасности. Сложность проверки определяет ведущий. Успех позволит замести следы, отчего посторонним будет сложнее понять, что система была взломана — вкупе с исчезновением всяких следов это должно повлиять на изменение секретности.",["summary"]="Пройдя формальную подготовку или прибегнув к методу проб и ошибок, вы научились работать с системами безопасности и их машинными духами. Вы получаете преимущество на все проверки, предпринятые, чтобы определить…"},
["inq_talent_16"]={["id"]="inq_talent_16",["name"]="ВСЕГДА В ТЕНЯХ",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=16,["requirementsText"]="три улучшения Скрытности.",["requirementsDeclared"]=true,["requirements"]={{["kind"]="skill_advancement",["skill"]="stealth",["min"]=3}},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nТребования: три улучшения Скрытности.\nЖёсткие тренировки и пережитые опасности сделали скрытность и ложь вашей второй натурой. Вы игнорируете помехи на проверки Скрытности, вызванные текущим уровнем секретности.",["summary"]="Жёсткие тренировки и пережитые опасности сделали скрытность и ложь вашей второй натурой. Вы игнорируете помехи на проверки Скрытности, вызванные текущим уровнем секретности."},
["inq_talent_17"]={["id"]="inq_talent_17",["name"]="ТАЙНЫЕ КАНАЛЫ СВЯЗИ",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=17,["requirementsText"]="",["requirementsDeclared"]=false,["requirements"]={},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nВы умеете организовать тайную встречу или незаметно передать зашифрованное сообщение и пароль. Ваши знания позволяют получать помощь и выходить на связь с разными службами тайно и не привлекая внимания. Когда вы в первый раз за задание делаете что-то, что вызывает потери секретности, эта потеря не происходит.",["summary"]="Вы умеете организовать тайную встречу или незаметно передать зашифрованное сообщение и пароль. Ваши знания позволяют получать помощь и выходить на связь с разными службами тайно и не привлекая внимания. Когда в…"},
["inq_talent_18"]={["id"]="inq_talent_18",["name"]="НЕЗАМЕТНАЯ МУТАЦИЯ",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=18,["requirementsText"]="",["requirementsDeclared"]=false,["requirements"]={},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nЧто-то в вашем геноме делает вас не совсем человеком и отдаляет от обычных людей — физически или духовно. Покровитель может закрывать на это глаза, а может вовсе не знать о вашей мутации. На первый взгляд вы выглядите нормально. Но если кто-то дознается до правды, он (весьма вероятно) будет считать вас отродьем.\n\nКогда вы приобретаете этот талант, сделайте бросок по столбцам полезных и вредных мутаций из таблицы ниже. Эффект выпавших вам вариантов описан в таблицах осквернений и мутаций на стр. 222–223 основной книги правил. Кроме того, всякий раз, когда вы получаете мутацию или осквернение из-за накопленной порчи, вы можете вместо этого получить одну случайную полезную и одну случайную вредную мутацию из таблицы ниже (сделайте два броска; перебросьте кости, если выпадет дубль).\n\n#### Незаметные мутации\n\n| к100 | Полезные мутации | Вредные мутации |\n|---:|---|---|\n| 01–10 | Тёмные видения (осквернение, 86–90) | Вкус пепла (осквернение, 81–85) |\n| 11–20 | Металлическая плоть (мутация, 91–95) | Ненормаль. аппетит (осквернение, 06–10) |\n| 21–30 | Нечеловеческая красота (мутация, 16–20) | Обмороки (осквернение, 46–50) |\n| 31–40 | Железная кожа (мутация, 21–25) | Бесконечный зуд (осквернение, 61–65) |\n| 41–50 | Световая непослед. (мутация, 76–80) | Подозрит. дурнота (осквернение, 21–25) |\n| 51–60 | Псих. пробуждение (осквернение, 96–00) | Распухший язык (мутация, 86–90) |\n| 61–70 | Раздутый зверь (мутация, 41–45) | Очарование смерти (осквернение, 51–55) |\n| 71–80 | Исцеление Варпом (мутация, 96–00) | Едкая кровь (мутация, 31–35) |\n| 81–90 | Чутьё Варпа (осквернение, 66–70) | Неизбывная паранойя (осквернение, 26–30) |\n| 91–00 | Колёса внутри колёс (осквернение, 56–60) | Иссохшее тело (мутация, 06–10) |",["summary"]="Что-то в вашем геноме делает вас не совсем человеком и отдаляет от обычных людей — физически или духовно. Покровитель может закрывать на это глаза, а может вовсе не знать о вашей мутации. На первый взгляд вы вы…"},
["inq_talent_19"]={["id"]="inq_talent_19",["name"]="НЕЗАМЕТНЫЙ ПСАЙКЕР",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=19,["requirementsText"]="Сила воли 40, талант Псайкер и три улучшения Психического мастерства.",["requirementsDeclared"]=true,["requirements"]={{["kind"]="attribute",["attribute"]="wil",["min"]=40},{["kind"]="talent",["talentId"]="talent_074"},{["kind"]="skill_advancement",["skill"]="psychic_mastery",["min"]=3}},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Лист 2 уменьшает результат броска феномена на 10. Проверка Скрытности и секретность учитываются вручную.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nТребования: Сила воли 40, талант Псайкер и три улучшения Психического мастерства.\nСуровые тренировки научили вас гасить сопутствующие проявления вашего психического дара. Ваши психосилы менее заметны для посторонних и свидетелей — особенно тех, кто не знает, как работают психосилы или не умеет распознавать псайкеров. Когда вы совершаете бросок на психические феномены, отнимите от результата 10. Кроме того, если, творя психосилу, вы рискуете снизить секретность, предпримите среднюю (+0) проверку Скрытности. Успех означает, что вы предотвращаете любые потери секретности от своих действий.",["summary"]="Суровые тренировки научили вас гасить сопутствующие проявления вашего психического дара. Ваши психосилы менее заметны для посторонних и свидетелей — особенно тех, кто не знает, как работают психосилы или не уме…"},
["inq_talent_20"]={["id"]="inq_talent_20",["name"]="ОСКВЕРНЁННОЕ ВМЕСТИЛИЩЕ",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=20,["requirementsText"]="",["requirementsDeclared"]=false,["requirements"]={},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nДобровольно или нет, вам довелось побывать вместилищем для демона и пережить болезненный экзорцизм. Пережитое оставило на вашей душе шрамы, отравило сон кошмарами и сделало душу глухой к этому миру. Инквизиция сочла вас полезным инструментом, но вы никогда не будете таким как прежде, а любой, кто узнает ваше прошлое, попытается убить вас на месте.\n\n- Вы получаете −1 успех в проверках Товарищества; пустота души, которую оставил демон, делает вас отстранённым.\n- Вы невосприимчивы к мутирующему воздействию порчи.\n- Вы получаете +1 успех в проверках Бдительности, предпринятых, чтобы обнаружить демонические сущности или связанные с демонами феномены.\n- Вы неуязвимы к повторной одержимости тем же самым демоническим существом.",["summary"]="Добровольно или нет, вам довелось побывать вместилищем для демона и пережить болезненный экзорцизм. Пережитое оставило на вашей душе шрамы, отравило сон кошмарами и сделало душу глухой к этому миру. Инквизиция …"},
["inq_talent_21"]={["id"]="inq_talent_21",["name"]="НЕСГИБАЕМАЯ ВОЛЯ",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=21,["requirementsText"]="Сила воли 40 и два улучшения Дисциплины.",["requirementsDeclared"]=true,["requirements"]={{["kind"]="attribute",["attribute"]="wil",["min"]=40},{["kind"]="skill_advancement",["skill"]="discipline",["min"]=2}},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nТребования: Сила воли 40 и два улучшения Дисциплины.\nВ столкновении с противником вы выказываете железную силу воли. Она может происходить от пламенной веры, пройденных битв или опыта выживания среди кошмара нижнего улья — так или иначе, вы знаете, как её применить. Потратив свободное действие, вы можете потратить очко судьбы, чтобы сконцентрироваться. При этом до конца сцены ваш бонус Силы воли удваивается.",["summary"]="В столкновении с противником вы выказываете железную силу воли. Она может происходить от пламенной веры, пройденных битв или опыта выживания среди кошмара нижнего улья — так или иначе, вы знаете, как её примени…"},
["inq_talent_22"]={["id"]="inq_talent_22",["name"]="ТЫ НИЧЕГО НЕ ВИДЕЛ",["source"]="INQ",["sourceBook"]="Руководство по Инквизиции для игрока",["sourcePage"]="63–67",["sourceOrder"]=22,["requirementsText"]="два улучшения в следующих умениях — Логика (Следствие), Скрытность, Техника (Безопасность).",["requirementsDeclared"]=true,["requirements"]={{["kind"]="manual_review",["sourceText"]="два улучшения в следующих умениях — Логика (Следствие), Скрытность, Техника (Безопасность).",["reason"]="Требования дополнительной книги проверяются вручную."}},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Руководство по Инквизиции для игрока, с. 63–67.\nТребования: два улучшения в следующих умениях — Логика (Следствие), Скрытность, Техника (Безопасность).\nВы научились заметать следы или вовсе не оставлять их за собой. Когда вы покидаете какое-то место, рискуя потерять секретность из-за своих действий там, вы можете попытаться избежать этого. Какая для этого нужна проверка — решать ведущему, который может выбрать один из следующих вариантов:\n\n- Логика (Следствие), чтобы уничтожить физические улики или замаскировать место боя под что-то менее подозрительное (скажем, придать вашей удавшейся засаде на еретиков вид обычного разбойного нападения).\n- Скрытность, чтобы попасть в нужное место и покинуть его, не привлекая внимания посторонних и зевак, чтобы замедлить распространение слухов или вовсе не давать пищи для них.\n- Техника (Безопасность), чтобы очистить или уничтожить пикт-писцы и другие средства слежения — это вызовет подозрения, но узнать вас будет сложнее.\n\nЛюбая проверка Логики или Техники занимает не меньше десяти минут.\n\n---\n\nКонец раздела «Таланты». Следующий раздел исходной книги — «Психосилы» (начинается на стр. 68). Правила фамильяров со стр. 101–110 сюда не включены; талант «Связь с фамильяром» сохранён, поскольку он является частью раздела талантов.",["summary"]="Вы научились заметать следы или вовсе не оставлять их за собой. Когда вы покидаете какое-то место, рискуя потерять секретность из-за своих действий там, вы можете попытаться избежать этого. Какая для этого нужн…"}
}, AM = {
["am_talent_01"]={["id"]="am_talent_01",["name"]="АС",["source"]="AM",["sourceBook"]="Арсеналы Махария",["sourcePage"]="112–113",["sourceOrder"]=1,["requirementsText"]="два улучшения в одной специализации Пилотирования.",["requirementsDeclared"]=true,["requirements"]={{["kind"]="specialization_advancement",["skill"]="piloting",["min"]=2}},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Арсеналы Махария, с. 112–113.\nТребования: два улучшения в одной специализации Пилотирования.\nВы провели за рулём или штурвалом своей любимой техники столько времени, что чувствуете её как продолжение своего тела, а её машинный дух — как часть своей души. Управляя техникой, что подходит под специализацию вашего умения Пилотирование, вы можете тратить очки судьбы на то, чтобы игнорировать все эффекты критического урона технике (включая состояния) до начала своего следующего хода.",["summary"]="Вы провели за рулём или штурвалом своей любимой техники столько времени, что чувствуете её как продолжение своего тела, а её машинный дух — как часть своей души. Управляя техникой, что подходит под специализаци…"},
["am_talent_02"]={["id"]="am_talent_02",["name"]="ТЩАТЕЛЬНОЕ ОБСЛУЖИВАНИЕ",["source"]="AM",["sourceBook"]="Арсеналы Махария",["sourcePage"]="112–113",["sourceOrder"]=2,["requirementsText"]="",["requirementsDeclared"]=false,["requirements"]={},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Арсеналы Махария, с. 112–113.\nВы учились ухаживать за своим оружием так, как этого требуют в Астра Милитарум, и так хорошо знаете его, что способны провести ремонт при помощи того, что найдётся у вас в карманах. Считается, что у вас всегда есть с собой набор по уходу за оружием (стр. 43), исключая случаи непредвиденных обстоятельств. Вы тратите на уход за оружием вдвое меньше времени или можете за обычное время поработать со своим оружием и оружием одного из товарищей.",["summary"]="Вы учились ухаживать за своим оружием так, как этого требуют в Астра Милитарум, и так хорошо знаете его, что способны провести ремонт при помощи того, что найдётся у вас в карманах. Считается, что у вас всегда …"},
["am_talent_03"]={["id"]="am_talent_03",["name"]="ЛИХАЧ",["source"]="AM",["sourceBook"]="Арсеналы Махария",["sourcePage"]="112–113",["sourceOrder"]=3,["requirementsText"]="два улучшения Пилотирования.",["requirementsDeclared"]=true,["requirements"]={{["kind"]="skill_advancement",["skill"]="piloting",["min"]=2}},["aliases"]={},["conditions"]={},["effects"]={{["kind"]="advantage",["value"]=1,["stacking"]="sum",["situational"]=true,["displayLabel"]="Лихач — выбранное при покупке действие водителя · +1 преимущество",["conditions"]={{["field"]="skill",["oneOf"]={"piloting"}}}}},["manualEffects"]={"Контекст, ступени таланта и прочие эффекты проверяет ведущий."},["automationStatus"]="partial",["automationNote"]="Бонус применяется после подтверждения подходящей ситуации и выбранной ступени таланта.",["description"]="Арсеналы Махария, с. 112–113.\nТребования: два улучшения Пилотирования.\nВы точно знаете, на что способен ваш автомобиль или танк и можете совершать удивительные манёвры, которые приводят в ужас пассажиров. Этот талант можно приобретать несколько раз. Всякий раз, приобретая его, выберите действие водителя (стр. 69–71). Всякий раз, когда вы предпринимаете это действие, вы получаете преимущество, но все ваши пассажиры обязаны пройти среднюю (+0) проверку Дисциплины (Самообладание или Страх) или будут Беспомощны до тех пор, пока вы не сделаете остановку.",["summary"]="Вы точно знаете, на что способен ваш автомобиль или танк и можете совершать удивительные манёвры, которые приводят в ужас пассажиров. Этот талант можно приобретать несколько раз. Всякий раз, приобретая его, выб…"},
["am_talent_04"]={["id"]="am_talent_04",["name"]="ЗНАТОК ВЗРЫВЧАТКИ",["source"]="AM",["sourceBook"]="Арсеналы Махария",["sourcePage"]="112–113",["sourceOrder"]=4,["requirementsText"]="одно улучшение Техники (Инженерного дела).",["requirementsDeclared"]=true,["requirements"]={{["kind"]="specialization_advancement",["skill"]="tech",["min"]=1,["name"]="Инженерное дело"}},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Арсеналы Махария, с. 112–113.\nТребования: одно улучшение Техники (Инженерного дела).\nБлагодаря обучению (официальному или нет) вы научились работать с множеством видов стандартной имперской взрывчатки и переделывать её под нужные задачи. Вы можете предпринять среднюю (+0) проверку Техники (Инженерного дела), чтобы потратить полчаса на то, чтобы поработать с гранатой или иной взрывчаткой. В случае успеха вы можете выбрать один вариант:\n\n- ☠ Сменить привязку оружия к специализации на Инженерное дело, Тяжёлое оружие или Метательное.\n- ☠ Добавить свойство Бронебойное (4).\n- ☠ Добавить свойство Взрыв.\n- ☠ Добавить свойство Состояние (Слепота, Глухота или Оглушение).\n- ☠ Переделать оружие в мину (стр. 59).",["summary"]="Благодаря обучению (официальному или нет) вы научились работать с множеством видов стандартной имперской взрывчатки и переделывать её под нужные задачи. Вы можете предпринять среднюю (+0) проверку Техники (Инже…"},
["am_talent_05"]={["id"]="am_talent_05",["name"]="ВЕРНЫЙ СПУТНИК",["source"]="AM",["sourceBook"]="Арсеналы Махария",["sourcePage"]="112–113",["sourceOrder"]=5,["requirementsText"]="Знакомый НПЦ, взаимодействие не менее трёх отдельных заданий, отношения нейтральные или лучше.",["requirementsDeclared"]=true,["requirements"]={{["kind"]="manual_review",["reason"]="Проверить историю отношений.",["sourceText"]="Знакомый НПЦ, взаимодействие не менее трёх отдельных заданий, отношения нейтральные или лучше."}},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Арсеналы Махария, с. 112–113.\nПодобно тому, как покровитель заметил вас благодаря вашим талантам, так и вы увидели восходящую звезду среди своих людей. Чтобы приобрести этот талант, у персонажа должен быть знакомый НИП, с которым он взаимодействовал несколько раз (например, контакт или наёмник). Отношения с этим человеком должны быть хотя бы нейтральными. Возможно, он показал себя надёжным напарником в нескольких опасных делах или остался «счастливым» единственным выжившим в катастрофе. Покровитель знает об этом человеке и может частично или полностью признавать его вашим агентом. Богатые покровители даже могут покрывать издержки на жизнь и снаряжение такого спутника, но большинство господ ждёт, чтобы этим займётесь вы (это ведь вы предложили такому человеку служить вам).\n\nВерный спутник создаётся из НИП, с которым вы взаимодействовали на протяжении хотя бы трёх отдельных заданий. Следуйте обычному процессу создания персонажа с описанными ниже изменениями. Установите величину всех его характеристик на 30, после чего примените преимущества происхождения, службы и роли (некоторые из них могут быть очевидны из того, что мы знаем об этом человеке). Вместо этого вы можете выбрать для спутника готовый профиль (см. раздел о наёмниках на стр. 97). Вы можете улучшать способности спутника, тратя на это опыт из своего запаса, но ведущий может даровать спутнику его личный опыт своим решением. Вы можете тратить и сжигать свои очки судьбы, применяя их эффект на спутника по тем же правилам, что они обычно воздействуют на вас.",["summary"]="Подобно тому, как покровитель заметил вас благодаря вашим талантам, так и вы увидели восходящую звезду среди своих людей. Чтобы приобрести этот талант, у персонажа должен быть знакомый НИП, с которым он взаимод…"},
["am_talent_06"]={["id"]="am_talent_06",["name"]="ЧАСТЬ КОМАНДЫ",["source"]="AM",["sourceBook"]="Арсеналы Махария",["sourcePage"]="112–113",["sourceOrder"]=6,["requirementsText"]="",["requirementsDeclared"]=false,["requirements"]={},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Арсеналы Махария, с. 112–113.\nВы умеете завоёвывать доверие пустоходов, независимо от того, в какой службе состоите. Они считают вас своим, готовы пригласить за игорный стол и поделиться сплетнями. В столовых вы легко можете получить лишнюю порцию, а охрана снисходительно отнесётся к вам, если заметит после отбоя. Злоупотребление такими узами легко уничтожит их, особенно если вы пользуетесь ими, чтобы прикрывать по-настоящему незаконные дела!",["summary"]="Вы умеете завоёвывать доверие пустоходов, независимо от того, в какой службе состоите. Они считают вас своим, готовы пригласить за игорный стол и поделиться сплетнями. В столовых вы легко можете получить лишнюю…"},
["am_talent_07"]={["id"]="am_talent_07",["name"]="ИСТРЕБИТЕЛЬ ТАНКОВ",["source"]="AM",["sourceBook"]="Арсеналы Махария",["sourcePage"]="112–113",["sourceOrder"]=7,["requirementsText"]="два улучшения Стрельбы (Тяжёлого оружия).",["requirementsDeclared"]=true,["requirements"]={{["kind"]="specialization_advancement",["skill"]="ranged",["min"]=2,["name"]="Тяжёлое оружие"}},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Арсеналы Махария, с. 112–113.\nТребования: два улучшения Стрельбы (Тяжёлого оружия).\nВы изучали чертежи боевой техники или часто сталкивались с ней в бою и научились замечать слабые места в конструкции и использовать их. Атакуя технику, вы наносите критическое попадание не только, если выбросите дубль, но и если выбросите круглое число (10, 20, 30 и т. д.).",["summary"]="Вы изучали чертежи боевой техники или часто сталкивались с ней в бою и научились замечать слабые места в конструкции и использовать их. Атакуя технику, вы наносите критическое попадание не только, если выбросит…"},
["am_talent_08"]={["id"]="am_talent_08",["name"]="КОЛЛЕКЦИОНЕР КНИГ",["source"]="AM",["sourceBook"]="Арсеналы Махария",["sourcePage"]="112–113",["sourceOrder"]=8,["requirementsText"]="",["requirementsDeclared"]=false,["requirements"]={},["aliases"]={},["conditions"]={},["effects"]={},["manualEffects"]={},["automationStatus"]="manual",["automationNote"]="Эффект применяет ведущий по описанию.",["description"]="Арсеналы Махария, с. 112–113.\nВы привыкли постоянно пополнять своё личное собрание имперских книг. После каждого задания вы можете получить книгу, связанную с одним умением — считается, что вы раздобыли её где-то в ходе задания. Эта книга должна иметь обычную или необычную доступность (см. раздел «Книги» на стр. 15).",["summary"]="Вы привыкли постоянно пополнять своё личное собрание имперских книг. После каждого задания вы можете получить книгу, связанную с одним умением — считается, что вы раздобыли её где-то в ходе задания. Эта книга д…"}
}}
-- END SUPPLEMENT TALENT DATABASE
local baseTalentDB = IMTalent.DB
IMTalent.nameIndex = {}
IMTalent.diagnostics = {}

local TALENT_CYRILLIC_CASE = {
    {"А", "а"}, {"Б", "б"}, {"В", "в"}, {"Г", "г"}, {"Д", "д"},
    {"Е", "е"}, {"Ё", "ё"}, {"Ж", "ж"}, {"З", "з"}, {"И", "и"},
    {"Й", "й"}, {"К", "к"}, {"Л", "л"}, {"М", "м"}, {"Н", "н"},
    {"О", "о"}, {"П", "п"}, {"Р", "р"}, {"С", "с"}, {"Т", "т"},
    {"У", "у"}, {"Ф", "ф"}, {"Х", "х"}, {"Ц", "ц"}, {"Ч", "ч"},
    {"Ш", "ш"}, {"Щ", "щ"}, {"Ъ", "ъ"}, {"Ы", "ы"}, {"Ь", "ь"},
    {"Э", "э"}, {"Ю", "ю"}, {"Я", "я"},
}

local TALENT_QUOTE_CHARS = {"«", "»", "„", "“", "”", "‟", "‹", "›", "‘", "’", "`", "´", "\"", "'"}
local TALENT_DASH_CHARS = {"‐", "‑", "‒", "–", "—", "―", "−"}

-- Чтение текста Sheet 1 следует тому же контракту, что PF90/PF97:
-- в MoonSharp используем Unicode code points; в обычном Lua декодируем UTF-8 bytes.
-- Не смешиваем string.byte/sub с Unicode-индексацией: эти API могут считать разные единицы.
local function talentReadCodepoint(text, index)
    if type(string.unicode) == "function" then
        local ok, codepoint = pcall(string.unicode, text, index)
        if ok and type(codepoint) == "number" then return codepoint, index + 1 end
        return nil, index
    end

    local first = text:byte(index)
    if first == nil then return nil, index end
    if first < 0x80 then return first, index + 1 end

    local count, codepoint, minimum
    if first >= 0xC2 and first <= 0xDF then
        count, codepoint, minimum = 1, first - 0xC0, 0x80
    elseif first >= 0xE0 and first <= 0xEF then
        count, codepoint, minimum = 2, first - 0xE0, 0x800
    elseif first >= 0xF0 and first <= 0xF4 then
        count, codepoint, minimum = 3, first - 0xF0, 0x10000
    else
        return -first, index + 1
    end
    if index + count > #text then return -first, index + 1 end
    for offset = 1, count do
        local nextByte = text:byte(index + offset)
        if nextByte == nil or nextByte < 0x80 or nextByte > 0xBF then
            return -first, index + 1
        end
        codepoint = codepoint * 64 + (nextByte - 0x80)
    end
    if codepoint < minimum or codepoint > 0x10FFFF
        or (codepoint >= 0xD800 and codepoint <= 0xDFFF) then
        return -first, index + 1
    end
    return codepoint, index + count + 1
end

local function talentEncodeCodepoint(codepoint)
    if codepoint < 0 then return string.char(-codepoint) end
    if type(string.unicode) == "function" then
        local ok, encoded = pcall(string.char, codepoint)
        if ok and type(encoded) == "string" then return encoded end
    end
    if codepoint < 0x80 then
        return string.char(codepoint)
    elseif codepoint < 0x800 then
        return string.char(0xC0 + math.floor(codepoint / 64), 0x80 + (codepoint % 64))
    elseif codepoint < 0x10000 then
        return string.char(0xE0 + math.floor(codepoint / 4096),
            0x80 + (math.floor(codepoint / 64) % 64), 0x80 + (codepoint % 64))
    end
    return string.char(0xF0 + math.floor(codepoint / 262144),
        0x80 + (math.floor(codepoint / 4096) % 64),
        0x80 + (math.floor(codepoint / 64) % 64), 0x80 + (codepoint % 64))
end

local function talentLowerCodepoint(codepoint)
    if codepoint >= 0x41 and codepoint <= 0x5A then return codepoint + 0x20 end
    if codepoint >= 0x0410 and codepoint <= 0x042F then return codepoint + 0x20 end
    if codepoint == 0x0401 then return 0x0451 end
    return codepoint
end

local function talentUpperCodepoint(codepoint)
    if codepoint >= 0x61 and codepoint <= 0x7A then return codepoint - 0x20 end
    if codepoint >= 0x0430 and codepoint <= 0x044F then return codepoint - 0x20 end
    if codepoint == 0x0451 then return 0x0401 end
    return codepoint
end

local function talentIsTrimWhitespace(codepoint)
    return codepoint >= 0x09 and codepoint <= 0x0D or codepoint == 0x20
end

function TALENT_PRIVATE.talentFirstCharacter(value)
    local text = tostring(value == nil and "" or value)
    local codepoint = talentReadCodepoint(text, 1)
    if codepoint == nil then return "" end
    return talentEncodeCodepoint(codepoint)
end

function TALENT_PRIVATE.talentTrim(value)
    local text = tostring(value == nil and "" or value)
    local codepoints, index = {}, 1
    if type(string.unicode) == "function" then
        while true do
            local codepoint, nextIndex = talentReadCodepoint(text, index)
            if codepoint == nil then break end
            codepoints[#codepoints + 1] = codepoint
            index = nextIndex
        end
    else
        while index <= #text do
            local codepoint, nextIndex = talentReadCodepoint(text, index)
            if codepoint == nil or nextIndex <= index then break end
            codepoints[#codepoints + 1] = codepoint
            index = nextIndex
        end
    end

    local first, last = 1, #codepoints
    while first <= last and talentIsTrimWhitespace(codepoints[first]) do first = first + 1 end
    while last >= first and talentIsTrimWhitespace(codepoints[last]) do last = last - 1 end
    if first > last then return "" end

    local output = {}
    for position = first, last do
        output[#output + 1] = talentEncodeCodepoint(codepoints[position])
    end
    return table.concat(output)
end

-- Каталог хранит канонические имена в верхнем регистре, но интерфейс показывает
-- обычное написание. Регистр меняем по Unicode code points, не через byte slicing
-- или Lua patterns над кириллицей.
function TALENT_PRIVATE.talentDisplayName(value)
    local text = tostring(value == nil and "" or value)
    local codepoints, index = {}, 1
    if type(string.unicode) == "function" then
        while true do
            local codepoint, nextIndex = talentReadCodepoint(text, index)
            if codepoint == nil then break end
            codepoints[#codepoints + 1] = codepoint
            index = nextIndex
        end
    else
        while index <= #text do
            local codepoint, nextIndex = talentReadCodepoint(text, index)
            if codepoint == nil or nextIndex <= index then break end
            codepoints[#codepoints + 1] = codepoint
            index = nextIndex
        end
    end

    local first, last = 1, #codepoints
    while first <= last and talentIsTrimWhitespace(codepoints[first]) do first = first + 1 end
    while last >= first and talentIsTrimWhitespace(codepoints[last]) do last = last - 1 end
    if first > last then return "" end

    local output = {}
    for position = first, last do
        local codepoint = talentLowerCodepoint(codepoints[position])
        if position == first then codepoint = talentUpperCodepoint(codepoint) end
        output[#output + 1] = talentEncodeCodepoint(codepoint)
    end
    return table.concat(output)
end

function IMTalent.normalizeName(value)
    local normalized = TALENT_PRIVATE.talentTrim(value)
    if normalized == "" then return "" end

    -- Lua string.lower зависит от locale и не гарантирует lowercase UTF-8 кириллицы.
    -- Lua 5.x с локалью Windows-1251 меняет отдельные байты UTF-8.
    if type(string.unicode) == "function" then
        normalized = string.lower(normalized)
    else
        normalized = normalized:gsub("[A-Z]", string.lower)
    end
    for i = 1, #TALENT_CYRILLIC_CASE do
        local pair = TALENT_CYRILLIC_CASE[i]
        normalized = normalized:gsub(pair[1], pair[2])
    end
    normalized = normalized:gsub("ё", "е")
    for i = 1, #TALENT_QUOTE_CHARS do
        normalized = normalized:gsub(TALENT_QUOTE_CHARS[i], "")
    end
    for i = 1, #TALENT_DASH_CHARS do
        normalized = normalized:gsub(TALENT_DASH_CHARS[i], "-")
    end
    -- NBSP и узкие пробелы не распознаются Lua-паттерном %s.
    normalized = normalized:gsub(" ", " "):gsub(" ", " "):gsub(" ", " ")
    local spaces = type(string.unicode) == "function" and "%s+" or "[ \t\r\n\v\f]+"
    normalized = normalized:gsub(spaces, " ")
    normalized = TALENT_PRIVATE.talentTrim(normalized)
    return normalized
end

local TALENT_REQUIREMENT_KINDS = {
    attribute = true,
    skill_advancement = true,
    specialization = true,
    specialization_advancement = true,
    talent = true,
    incompatible_talent = true,
    any_of = true,
    manual_review = true,
}

-- Из механических эффектов в PF129 поддержан только sl_adjustment. Каталог
-- содержит 93 исходных описания, но они не активируют механику без отдельного
-- проверенного обработчика эффекта.
local TALENT_SUPPORTED_EFFECTS = {sl_adjustment = true, advantage = true}
-- Категории сверены с фактическими testContext вызовами Sheet 2.
-- Неизвестные значения исключаются, чтобы опечатка не активировала правило.
local TALENT_CONTEXT_CATEGORIES = {
    test = true, defense = true, resistance = true, technical = true,
    melee_attack = true, ranged_attack = true,
}
local TALENT_CONTEXT_FIELD_TYPES = {
    label="string", targetId="string", category="string", actionType="string",
    attribute="string", skill="string", specialization="string", weaponKind="string",
    ignoreDarkSource="string", targetZone="scalar", attackRange="number",
    combat="boolean", action="boolean", reaction="boolean", vision="boolean",
    hearing="boolean", movement="boolean", meleeAttack="boolean", rangedAttack="boolean",
    fearSourceRelated="boolean", escapeAction="boolean", rollRequest="boolean",
    corruptionResistance="boolean",
    explosive="boolean", targetProne="boolean", isThrown="boolean", ignoreDark="boolean",
    pointAttack="boolean", ignoreCover="boolean",
}
local talentActionSequence = 0
local TALENT_CONTEXT_TOKEN = {}
local TALENT_PACKET_TOKEN = {}
local TALENT_ACTION_RESERVATIONS = {}
local talentApplicationPrompt = nil
TALENT_PRIVATE.stunReaction = {
    token = {},
    queue = {},
    active = false,
    highestSeqByGuid = {},
    queueLimit = 16,
}
local TALENT_RESERVED_RESOURCES = {}
local TALENT_LIFECYCLE_EVENTS = {
    after_roll = true, after_action = true, end_turn = true, end_scene = true,
    start_encounter = true, end_encounter = true, end_mission = true, manual_reset = true,
}
local TALENT_ATTRIBUTE_IDS = {
    ws=true, bs=true, str=true, tgh=true, ag=true, int=true, per=true, wil=true, fel=true,
}

function TALENT_PRIVATE.talentArrayLength(value)
    if type(value) ~= "table" then return nil end
    local count, maxIndex = 0, 0
    for key in pairs(value) do
        if type(key) ~= "number" or key < 1 or key ~= math.floor(key) then
            return nil
        end
        count = count + 1
        if key > maxIndex then maxIndex = key end
    end
    if count ~= maxIndex then return nil end
    return count
end

function TALENT_PRIVATE.talentNonEmptyString(value)
    return type(value) == "string" and TALENT_PRIVATE.talentTrim(value) ~= ""
end

function TALENT_PRIVATE.talentNonNegativeInteger(value)
    return type(value) == "number" and value >= 0 and value == math.floor(value)
end

function TALENT_PRIVATE.talentSortedKeys(source)
    local keys = {}
    for key in pairs(source) do keys[#keys + 1] = key end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

function TALENT_PRIVATE.talentFiniteNumber(value)
    return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

function TALENT_PRIVATE.talentContextValueIsValid(expectedType, value)
    if expectedType == "scalar" then
        return type(value) == "string" and TALENT_PRIVATE.talentTrim(value) ~= "" or TALENT_PRIVATE.talentFiniteNumber(value)
    elseif expectedType == "number" then
        return TALENT_PRIVATE.talentFiniteNumber(value)
    elseif expectedType == "string" then
        return type(value) == "string" and TALENT_PRIVATE.talentTrim(value) ~= ""
    end
    return type(value) == expectedType
end

function TALENT_PRIVATE.talentConditionShapeIsKnown(condition)
    if type(condition) ~= "table" or type(condition.field) ~= "string" then return false end
    local expectedType = TALENT_CONTEXT_FIELD_TYPES[condition.field]
    if expectedType == nil or condition.op ~= nil then return false end

    local hasEquals = condition.equals ~= nil
    local hasOneOf = condition.oneOf ~= nil
    if hasEquals == hasOneOf then return false end
    for key in pairs(condition) do
        if key ~= "field" and key ~= "equals" and key ~= "oneOf" then return false end
    end

    local values = nil
    if hasOneOf then
        local length = TALENT_PRIVATE.talentArrayLength(condition.oneOf)
        if length == nil or length < 1 then return false end
        for i = 1, length do
            local value = condition.oneOf[i]
            if condition.field == "category" and TALENT_CONTEXT_CATEGORIES[value] ~= true then
                return false
            end
            if not TALENT_PRIVATE.talentContextValueIsValid(expectedType, value) then return false end
        end
        return true
    end

    if condition.field == "category" and TALENT_CONTEXT_CATEGORIES[condition.equals] ~= true then
        return false
    end
    return TALENT_PRIVATE.talentContextValueIsValid(expectedType, condition.equals)
end

function TALENT_PRIVATE.talentRequirementShapeIsKnown(requirement)
    if type(requirement) ~= "table" or not TALENT_REQUIREMENT_KINDS[requirement.kind] then
        return false
    end
    local kind = requirement.kind
    if kind == "manual_review" then
        return TALENT_PRIVATE.talentNonEmptyString(requirement.reason)
            and TALENT_PRIVATE.talentNonEmptyString(requirement.sourceText)
    elseif kind == "any_of" then
        local length = TALENT_PRIVATE.talentArrayLength(requirement.options)
        if length == nil or length < 1 then return false end
        for i = 1, length do
            local option = requirement.options[i]
            -- Alternatives are deliberately limited to individually checkable
            -- specialization-advancement requirements in this catalogue.
            if type(option) ~= "table" or option.kind ~= "specialization_advancement"
                or not TALENT_PRIVATE.talentRequirementShapeIsKnown(option) then
                return false
            end
        end
        return true
    elseif kind == "attribute" then
        local hasMinimum = requirement.min ~= nil
        local hasMaximum = requirement.max ~= nil
        return TALENT_ATTRIBUTE_IDS[requirement.attribute] == true
            and (hasMinimum or hasMaximum)
            and (not hasMinimum or TALENT_PRIVATE.talentNonNegativeInteger(requirement.min))
            and (not hasMaximum or TALENT_PRIVATE.talentNonNegativeInteger(requirement.max))
            and (not (hasMinimum and hasMaximum) or requirement.min <= requirement.max)
    elseif kind == "skill_advancement" then
        local hasMinimum = requirement.min ~= nil
        local hasMaximum = requirement.max ~= nil
        return type(requirement.skill) == "string"
            and IM_SKILL_BY_KEY ~= nil and IM_SKILL_BY_KEY[requirement.skill] ~= nil
            and (hasMinimum or hasMaximum)
            and (not hasMinimum or TALENT_PRIVATE.talentNonNegativeInteger(requirement.min))
            and (not hasMaximum or TALENT_PRIVATE.talentNonNegativeInteger(requirement.max))
            and (not (hasMinimum and hasMaximum) or requirement.min <= requirement.max)
    elseif kind == "specialization_advancement" then
        return type(requirement.skill) == "string"
            and IM_SKILL_BY_KEY ~= nil and IM_SKILL_BY_KEY[requirement.skill] ~= nil
            and TALENT_PRIVATE.talentNonNegativeInteger(requirement.min)
            and (requirement.name == nil or TALENT_PRIVATE.talentNonEmptyString(requirement.name))
    elseif kind == "specialization" then
        return TALENT_PRIVATE.talentNonEmptyString(requirement.name)
            and (requirement.skill == nil
                or (type(requirement.skill) == "string" and IM_SKILL_BY_KEY ~= nil
                    and IM_SKILL_BY_KEY[requirement.skill] ~= nil))
    elseif kind == "talent" or kind == "incompatible_talent" then
        return type(requirement.talentId) == "string"
            and requirement.talentId:match("^[a-z0-9][a-z0-9_%-]*$") ~= nil
    end
    return false
end

function TALENT_PRIVATE.talentConsumptionEntries(consumption)
    if consumption == nil then return {} end
    if type(consumption) ~= "table" then return nil end
    local entries = {}
    if consumption.resourceId ~= nil or consumption.amount ~= nil then
        entries[1] = consumption
    else
        local length = TALENT_PRIVATE.talentArrayLength(consumption)
        if length == nil then return nil end
        for i = 1, length do entries[#entries + 1] = consumption[i] end
    end
    for i = 1, #entries do
        local entry = entries[i]
        if type(entry) ~= "table"
            or type(entry.resourceId) ~= "string"
            or entry.resourceId:match("^[a-z0-9][a-z0-9_%-]*$") == nil
            or not TALENT_PRIVATE.talentNonNegativeInteger(entry.amount)
            or entry.amount <= 0 then
            return nil
        end
    end
    return entries
end

function TALENT_PRIVATE.talentNormalizeContextFilter(filter)
    if filter == nil then return {} end
    if type(filter) ~= "table" then return nil end
    local normalized = {}
    for key, value in pairs(filter) do
        local expectedType = type(key) == "string" and TALENT_CONTEXT_FIELD_TYPES[key] or nil
        if expectedType == nil or key == "label" or key == "targetId"
            or (key == "category" and TALENT_CONTEXT_CATEGORIES[value] ~= true)
            or not TALENT_PRIVATE.talentContextValueIsValid(expectedType, value) then
            return nil
        end
        normalized[key] = value
    end
    return normalized
end

-- Проверяет структуру независимо для каждой записи: ошибка одной записи не
-- делает недоступными остальные. Неизвестный requirement остаётся явным
-- предупреждением в checkRequirements, поскольку требования не отключают талант.
function TALENT_PRIVATE.inspectDB(db)
    local source = db == nil and IMTalent.DB or db
    local report = {valid = 0, invalid = 0, conflicts = 0, diagnostics = {}, records = {}}
    if type(source) ~= "table" then
        report.invalid = 1
        report.diagnostics[1] = "DB должна быть таблицей"
        return report, {}
    end

    -- Срок жизни ключей ограничен одной проверкой. Изменение каталога не требует сброса кэша.
    local names, ids = {}, {}
    local function validName(value)
        if type(value) ~= "string" then return false end
        if names[value] == nil then names[value] = IMTalent.normalizeName(value) end
        return names[value] ~= ""
    end
    local keys = TALENT_PRIVATE.talentSortedKeys(source)
    for i = 1, #keys do
        local key = keys[i]
        local record = source[key]
        local recordValid = true
        local function diagnose(message, invalid)
            report.diagnostics[#report.diagnostics + 1] = message
            if invalid then recordValid = false end
        end

        if type(key) ~= "string" or type(record) ~= "table"
            or type(record.id) ~= "string" or record.id ~= key
            or record.id:match("^[a-z0-9][a-z0-9_%-]*$") == nil then
            diagnose("Некорректный id записи: " .. tostring(key), true)
        end
        if type(record) == "table" then
            if not validName(record.name) then
                diagnose("Пустое/некорректное имя: " .. tostring(key), true)
            end
            if not TALENT_PRIVATE.talentNonEmptyString(record.description) then
                diagnose("Нет полного description: " .. tostring(key), true)
            end
            if record.summary ~= nil and type(record.summary) ~= "string" then
                diagnose("Некорректный summary: " .. tostring(key), true)
            end
            local aliasesLength = TALENT_PRIVATE.talentArrayLength(record.aliases)
            if aliasesLength == nil then
                diagnose("aliases должны быть плотным массивом: " .. tostring(key), true)
            else
                for aliasIndex = 1, aliasesLength do
                    if not validName(record.aliases[aliasIndex]) then
                        diagnose("Пустой/некорректный alias: " .. tostring(key), true)
                    end
                end
            end
            if TALENT_PRIVATE.talentArrayLength(record.requirements) == nil then
                diagnose("requirements должны быть плотным массивом: " .. tostring(key), true)
            end
            if record.automationStatus ~= nil and record.automationStatus ~= "manual"
                and record.automationStatus ~= "partial" and record.automationStatus ~= "automatic" then
                diagnose("Неизвестный automationStatus: " .. tostring(key), true)
            end
            if record.automationNote ~= nil and type(record.automationNote) ~= "string" then
                diagnose("Некорректный automationNote: " .. tostring(key), true)
            end
            local manualEffectsLength = record.manualEffects == nil and 0
                or TALENT_PRIVATE.talentArrayLength(record.manualEffects)
            if manualEffectsLength == nil then
                diagnose("manualEffects должен быть плотным массивом: " .. tostring(key), true)
            else
                for manualIndex = 1, manualEffectsLength do
                    if not TALENT_PRIVATE.talentNonEmptyString(record.manualEffects[manualIndex]) then
                        diagnose("Пустой manualEffect: " .. tostring(key), true)
                    end
                end
            end
            local conditionsLength = TALENT_PRIVATE.talentArrayLength(record.conditions)
            if conditionsLength == nil then
                diagnose("conditions должны быть плотным массивом: " .. tostring(key), true)
            else
                for conditionIndex = 1, conditionsLength do
                    if not TALENT_PRIVATE.talentConditionShapeIsKnown(record.conditions[conditionIndex]) then
                        diagnose("Неизвестное/некорректное условие: " .. tostring(key), true)
                    end
                end
            end
            local effectsLength = TALENT_PRIVATE.talentArrayLength(record.effects)
            if effectsLength == nil then
                diagnose("effects должны быть плотным массивом: " .. tostring(key), true)
            else
                for effectIndex = 1, effectsLength do
                    local effect = record.effects[effectIndex]
                    if type(effect) ~= "table" or type(effect.kind) ~= "string"
                        or TALENT_SUPPORTED_EFFECTS[effect.kind] ~= true then
                        diagnose("Неизвестный/некорректный effect kind: " .. tostring(key), true)
                    elseif (effect.kind == "sl_adjustment" or effect.kind == "advantage")
                        and (type(effect.value) ~= "number" or effect.value ~= math.floor(effect.value)
                            or not TALENT_PRIVATE.talentFiniteNumber(effect.value) or effect.stacking ~= "sum") then
                        diagnose("Некорректный sl_adjustment или не задан stacking=sum: " .. tostring(key), true)
                    elseif type(effect) == "table" and effect.conditions ~= nil then
                        local effectConditionsLength = TALENT_PRIVATE.talentArrayLength(effect.conditions)
                        if effectConditionsLength == nil then
                            diagnose("conditions эффекта должны быть плотным массивом: " .. tostring(key), true)
                        else
                            for effectConditionIndex = 1, effectConditionsLength do
                                if not TALENT_PRIVATE.talentConditionShapeIsKnown(effect.conditions[effectConditionIndex]) then
                                    diagnose("Некорректное условие эффекта: " .. tostring(key), true)
                                end
                            end
                        end
                    end
                end
            end
            if record.automationStatus == "partial"
                and (effectsLength == nil or effectsLength < 1
                    or manualEffectsLength == nil or manualEffectsLength < 1
                    or not TALENT_PRIVATE.talentNonEmptyString(record.automationNote)) then
                diagnose("partial требует активную и явно описанную ручную ветвь: " .. tostring(key), true)
            elseif record.automationStatus == "automatic"
                and (effectsLength == nil or effectsLength < 1 or manualEffectsLength ~= 0) then
                diagnose("automatic требует effect и не допускает manualEffects: " .. tostring(key), true)
            end
            if record.consumption ~= nil and TALENT_PRIVATE.talentConsumptionEntries(record.consumption) == nil then
                diagnose("Некорректный consumption (resourceId/amount): " .. tostring(key), true)
            end

            local requirementsLength = TALENT_PRIVATE.talentArrayLength(record.requirements)
            if requirementsLength ~= nil then
                for requirementIndex = 1, requirementsLength do
                    local requirement = record.requirements[requirementIndex]
                    if not TALENT_PRIVATE.talentRequirementShapeIsKnown(requirement) then
                        local kind = type(requirement) == "table" and requirement.kind or nil
                        diagnose("Неизвестное/некорректное требование " .. tostring(kind)
                            .. " в " .. tostring(key), false)
                    end
                end
            end
        end

        if recordValid then
            report.valid = report.valid + 1
            report.records[key] = record
            ids[#ids+1] = key
        else
            report.invalid = report.invalid + 1
        end
    end

    -- ids уже упорядочены. Сначала канонические имена, затем псевдонимы.
    -- Владельцев храним отдельно, чтобы конфликт с псевдонимом не менял диагностику следующих.
    local canonicalOwners, index = {}, {}
    for i = 1, #ids do
        local record = report.records[ids[i]]
        local normalized = names[record.name]
        local previous = canonicalOwners[normalized]
        if previous == nil then
            canonicalOwners[normalized], index[normalized] = record, record
        elseif previous ~= false and previous.id ~= record.id then
            canonicalOwners[normalized], index[normalized] = false, false
            report.conflicts = report.conflicts + 1
            report.diagnostics[#report.diagnostics + 1] = "Дублируется каноническое имя: " .. normalized
        end
    end
    for i = 1, #ids do
        local record = report.records[ids[i]]
        for aliasIndex = 1, #record.aliases do
            local normalized = names[record.aliases[aliasIndex]]
            local canonical = canonicalOwners[normalized]
            if canonical ~= nil then
                if canonical == false or canonical.id ~= record.id then
                    index[normalized] = false
                    report.conflicts = report.conflicts + 1
                    report.diagnostics[#report.diagnostics + 1] = "Псевдоним перекрыт каноническим именем: " .. normalized
                end
            else
                local previous = index[normalized]
                if previous == nil then
                    index[normalized] = record
                elseif previous ~= false and previous.id ~= record.id then
                    index[normalized] = false
                    report.conflicts = report.conflicts + 1
                    report.diagnostics[#report.diagnostics + 1] = "Неоднозначный псевдоним: " .. normalized
                end
            end
        end
    end
    return report, index
end

function IMTalent.validateDB(db)
    local report = TALENT_PRIVATE.inspectDB(db)
    return report
end

-- Неоднозначное имя остаётся в индексе со значением false.
function IMTalent.buildNameIndex(db)
    local report, index = TALENT_PRIVATE.inspectDB(db)
    return index, report.diagnostics, report
end

function IMTalent.rebuildIndex()
    local records = IMTalent.DB
    if records == baseTalentDB then
        records = {}
        for id, record in pairs(baseTalentDB) do records[id] = record end
        for _, catalog in pairs(IMTalent.supplementDB) do
            for id, record in pairs(catalog) do records[id] = record end
        end
    end
    local index, diagnostics, report = IMTalent.buildNameIndex(records)
    IMTalent.nameIndex = index
    IMTalent.diagnostics = diagnostics
    IMTalent.validRecords = report.records
    IMTalent.validationReport = report
    return report.invalid == 0 and report.conflicts == 0, diagnostics
end

function IMTalent.findByName(value, index)
    local normalized = IMTalent.normalizeName(value)
    if normalized == "" then return nil, "empty" end
    local source = type(index) == "table" and index or IMTalent.nameIndex
    local record = source[normalized]
    if record == false then return nil, "ambiguous" end
    if type(record) ~= "table" then return nil, "unknown" end
    return record
end

function IMTalent.buildContext(rawContext, actionId)
    local source = type(rawContext) == "table" and rawContext or {}
    local context = {diagnostics = {}, _talentContext = TALENT_CONTEXT_TOKEN}
    for _, key in ipairs(TALENT_PRIVATE.talentSortedKeys(source)) do
        local expectedType = type(key) == "string" and TALENT_CONTEXT_FIELD_TYPES[key] or nil
        if expectedType == nil then
            context.diagnostics[#context.diagnostics + 1] = {code="context_field_excluded", field=tostring(key)}
        elseif key == "category" and TALENT_CONTEXT_CATEGORIES[source[key]] ~= true then
            context.diagnostics[#context.diagnostics + 1] = {code="context_value_unsupported", field=key}
        elseif TALENT_PRIVATE.talentContextValueIsValid(expectedType, source[key]) then
            context[key] = source[key]
        else
            context.diagnostics[#context.diagnostics + 1] = {code="context_field_invalid", field=key}
        end
    end
    if actionId ~= nil and ((type(actionId) == "string" and TALENT_PRIVATE.talentTrim(actionId) ~= "")
        or TALENT_PRIVATE.talentFiniteNumber(actionId)) then
        context.actionId = tostring(actionId)
    else
        if actionId ~= nil then
            context.diagnostics[#context.diagnostics + 1] = {code="action_id_invalid"}
        end
        talentActionSequence = talentActionSequence + 1
        context.actionId = "talent-action-" .. tostring(talentActionSequence)
    end
    if type(rawContext) ~= "table" then
        context.diagnostics[#context.diagnostics + 1] = {code="context_missing"}
    end
    return context
end

function TALENT_PRIVATE.talentConditionsMatch(recordOrConditions, context)
    local conditions = type(recordOrConditions) == "table" and recordOrConditions.conditions
        or recordOrConditions or {}
    if type(conditions) ~= "table" then return false, "condition_data_invalid" end
    local length = TALENT_PRIVATE.talentArrayLength(conditions)
    if length == nil then return false, "condition_data_invalid" end
    local values = type(context) == "table" and context or {}
    for i = 1, length do
        local condition = conditions[i]
        if not TALENT_PRIVATE.talentConditionShapeIsKnown(condition) then
            return false, "condition_data_invalid", type(condition) == "table" and condition.field or nil
        end
        local actual = values[condition.field]
        if actual == nil then
            return false, "condition_context_missing", condition.field
        end
        local matched = false
        if condition.oneOf ~= nil then
            for optionIndex = 1, #condition.oneOf do
                local expected = condition.oneOf[optionIndex]
                if type(actual) == type(expected) and actual == expected then
                    matched = true
                    break
                end
            end
        else
            matched = type(actual) == type(condition.equals) and actual == condition.equals
        end
        if not matched then return false, "condition_not_met", condition.field end
    end
    return true
end

function IMTalent.collectForRoll(rawContext)
    if IMMASTER_MODE == true then return nil end
    return IMTalent.collectEffects(rawContext)
end

function IMTalent.collectEffects(rawContext)
    local context = type(rawContext) == "table" and rawContext._talentContext == TALENT_CONTEXT_TOKEN
        and rawContext or IMTalent.buildContext(rawContext)
    local packet = {
        actionId = context.actionId,
        context = context,
        effects = {},
        aggregates = {sl_adjustment = 0},
        pendingConsumption = {},
        diagnostics = {},
        _talentPacketToken = TALENT_PACKET_TOKEN,
    }
    for i = 1, #(context.diagnostics or {}) do
        packet.diagnostics[#packet.diagnostics + 1] = context.diagnostics[i]
    end
    if IMMASTER_MODE == true then
        packet.disabled = true
        packet.diagnostics[#packet.diagnostics + 1] = {code="master_mode_disabled"}
        return packet
    end
    if sheetState == nil or type(sheetState.values) ~= "table" then
        packet.diagnostics[#packet.diagnostics + 1] = {code="sheet_state_missing"}
        return packet
    end

    for row = 1, IMTalent.ROWS do
        local name = sheetState.values["talent_name_" .. tostring(row)]
        if TALENT_PRIVATE.talentTrim(name) ~= "" then
            local record, reason = IMTalent.findByName(name)
            if record == nil then
                packet.diagnostics[#packet.diagnostics + 1] = {
                    code = reason == "ambiguous" and "talent_name_ambiguous" or "talent_unknown",
                    row = row, name = tostring(name),
                }
            else
                local conditionsMatch, conditionReason, conditionField = TALENT_PRIVATE.talentConditionsMatch(record, context)
                if not conditionsMatch then
                    packet.diagnostics[#packet.diagnostics + 1] = {
                        code = conditionReason, talentId = record.id, row = row, field = conditionField,
                    }
                else
                    local effectsBefore = #packet.effects
                    if record.automationStatus ~= "automatic" and record.automationStatus ~= "partial" then
                        if #record.effects > 0 then
                            packet.diagnostics[#packet.diagnostics + 1] = {
                                code="effect_not_automated", talentId=record.id, row=row,
                            }
                        end
                    else
                        for effectIndex = 1, #record.effects do
                            local effect = record.effects[effectIndex]
                            local effectConditionsMatch, effectConditionReason, effectConditionField =
                                TALENT_PRIVATE.talentConditionsMatch(effect.conditions, context)
                            if not effectConditionsMatch then
                                packet.diagnostics[#packet.diagnostics + 1] = {
                                    code=effectConditionReason, talentId=record.id, row=row,
                                    field=effectConditionField, effectIndex=effectIndex,
                                }
                            elseif type(effect) == "table" and TALENT_SUPPORTED_EFFECTS[effect.kind]
                                and TALENT_PRIVATE.talentFiniteNumber(effect.value) and effect.value == math.floor(effect.value)
                                and effect.stacking == "sum" then
                                packet.effects[#packet.effects + 1] = {
                                    talentId = record.id,
                                    talentName = record.name,
                                    kind = effect.kind,
                                    value = effect.value,
                                    stacking = effect.stacking,
                                    source = "talent:" .. record.id,
                                    row = row,
                                    effectIndex = effectIndex,
                                    displayLabel = effect.displayLabel,
                                    situational = effect.situational == true,
                                }
                                packet.aggregates[effect.kind] = (packet.aggregates[effect.kind] or 0) + effect.value
                            else
                                packet.diagnostics[#packet.diagnostics + 1] = {
                                    code="effect_invalid_or_unsupported", talentId=record.id, row=row,
                                    effectIndex=effectIndex,
                                }
                            end
                        end
                    end
                    -- Расход принадлежит подтверждённому применённому таланту,
                    -- а не одному лишь факту совпадения имени или условия.
                    if #packet.effects > effectsBefore then
                        local costs = TALENT_PRIVATE.talentConsumptionEntries(record.consumption)
                        for costIndex = 1, #(costs or {}) do
                            local cost = costs[costIndex]
                            packet.pendingConsumption[#packet.pendingConsumption + 1] = {
                                talentId = record.id,
                                talentName = record.name,
                                resourceId = cost.resourceId,
                                amount = cost.amount,
                                row = row,
                            }
                        end
                    end
                end
            end
        end
    end
    packet.isEmpty = #packet.effects == 0
    return packet
end

function IMTalent.isApplicationPending()
    return talentApplicationPrompt ~= nil
end

function IMTalent.filterPacket(packet, selectedByIndex)
    if type(packet) ~= "table" or packet._talentPacketToken ~= TALENT_PACKET_TOKEN
        or type(packet.effects) ~= "table" or type(selectedByIndex) ~= "table" then
        return nil
    end

    local selectedEffects = {}
    local selectedRows = {}
    local selectedCount = 0
    for index = 1, #packet.effects do
        if selectedByIndex[index] == true then
            local effect = packet.effects[index]
            if type(effect) == "table" then
                selectedEffects[#selectedEffects + 1] = effect
                if type(effect.row) == "number" then selectedRows[effect.row] = true end
                selectedCount = selectedCount + 1
            end
        end
    end
    if selectedCount == 0 then return nil end
    if selectedCount == #packet.effects then return packet end

    local filtered = {
        actionId = packet.actionId,
        context = packet.context,
        effects = selectedEffects,
        aggregates = {sl_adjustment = 0},
        pendingConsumption = {},
        diagnostics = {},
        _talentPacketToken = TALENT_PACKET_TOKEN,
    }
    for i = 1, #selectedEffects do
        local effect = selectedEffects[i]
        if TALENT_SUPPORTED_EFFECTS[effect.kind] and TALENT_PRIVATE.talentFiniteNumber(effect.value) then
            filtered.aggregates[effect.kind] = (filtered.aggregates[effect.kind] or 0) + effect.value
        end
    end
    for i = 1, #(packet.pendingConsumption or {}) do
        local cost = packet.pendingConsumption[i]
        if type(cost) == "table" and selectedRows[cost.row] == true then
            filtered.pendingConsumption[#filtered.pendingConsumption + 1] = cost
        end
    end
    for i = 1, #(packet.diagnostics or {}) do
        filtered.diagnostics[#filtered.diagnostics + 1] = packet.diagnostics[i]
    end
    filtered.isEmpty = false
    return filtered
end

-- У TTS 2.0 появились дополнительные места. Пустая visibility открыла бы окно всем.
local function talentPromptSeat(color)
    if type(color)~="string" or not color:match("^[A-Za-z]+$") then return false end
    if color=="Black" or color=="Grey" then return true end
    local ok,seats=pcall(function() return Player.getColors() end)
    if ok and type(seats)=="table" and next(seats) then
        for _,seat in ipairs(seats) do
            if seat==color then return true end
        end
        return false
    end
    -- Совместимость со средами, где есть только Player[color].
    local player=getPlayerObject(color)
    return player~=nil and player.color==color
end

local function talentPromptPlayerColor(player)
    local ok, color = pcall(function() return player.color end)
    if ok and type(color) == "string" then return color end
    return nil
end

local function talentPromptIsOwner(player, prompt)
    return prompt ~= nil and talentPromptPlayerColor(player) == prompt.playerColor
end

local function talentPromptEffectLabel(effect)
    if TALENT_PRIVATE.talentNonEmptyString(effect.displayLabel) then return effect.displayLabel end
    local name = TALENT_PRIVATE.talentNonEmptyString(effect.talentName) and effect.talentName or "Талант"
    if effect.kind == "sl_adjustment" and TALENT_PRIVATE.talentFiniteNumber(effect.value) then
        local sign = effect.value > 0 and "+" or ""
        return name .. " — " .. sign .. tostring(effect.value) .. " КУ"
    end
    return name .. " — " .. tostring(effect.kind or "эффект")
end

local function clearTalentPromptUi()
    pcall(IM_S1_Fields.showPrompt, nil)
end

local function finishTalentPrompt(prompt, selectedPacket)
    if prompt == nil or talentApplicationPrompt ~= prompt then return false end
    talentApplicationPrompt = nil
    clearTalentPromptUi()
    local ok, err = pcall(prompt.onApply, selectedPacket)
    if not ok and type(reportSheet1Error) == "function" then
        reportSheet1Error("IMTalent grouped prompt / onApply", err)
    end
    if type(TALENT_PRIVATE.stunReaction.drain) == "function" then pcall(TALENT_PRIVATE.stunReaction.drain) end
    return ok
end

local function buildTalentPromptXml(prompt)
    local effects = {}
    for index, effect in ipairs(prompt.packet.effects) do
        effects[index] = {tag="Toggle", attributes={id="talent_prompt_effect_"..index,
            text=talentPromptEffectLabel(effect), isOn=tostring(prompt.selected[index]), onValueChanged="IMTalentPromptToggle"}}
    end
    local content = {
        {tag="Text",attributes={text=prompt.packet.promptTitle or "Применение эффектов талантов",fontSize="26",color="#FFFFFF"}},
        {tag="Text",attributes={text=prompt.packet.promptDescription or "Все подходящие эффекты отмечены. Снимите отметки, которые не хотите применять.",fontSize="17",color="#D6DEE8"}},
        {tag="VerticalLayout",attributes={spacing="6",childForceExpandWidth="true",childForceExpandHeight="false"},children=effects},
        {tag="HorizontalLayout",attributes={spacing="10",childForceExpandWidth="true",childForceExpandHeight="false"},children={
            {tag="Button",attributes={id="talent_prompt_apply",text=prompt.packet.promptApplyLabel or "Применить отмеченные",onClick="IMTalentPromptApply"}},
            {tag="Button",attributes={id="talent_prompt_skip",text=prompt.packet.promptSkipLabel or "Бросить без талантов",onClick="IMTalentPromptSkip"}},
        }},
    }
    return {tag="Panel",attributes={id="talent_prompt_root",width="720",height=tostring(math.min(1000,250+#effects*58)),
        color="#202A35",allowDragging="true",rectAlignment="MiddleCenter",visibility=prompt.playerColor},
        children={{tag="VerticalLayout",attributes={padding="18",spacing="10",childForceExpandWidth="true",childForceExpandHeight="false"},children=content}}}
end

function IMTalentPromptToggle(player, value, id)
    local prompt = talentApplicationPrompt
    if not talentPromptIsOwner(player, prompt) then return false end
    local index = type(id) == "string" and tonumber(id:match("^talent_prompt_effect_(%d+)$")) or nil
    if index == nil or index < 1 or index > #prompt.packet.effects then return false end
    local normalized = type(value) == "boolean" and value
        or tostring(value):lower() == "true" or tostring(value) == "1"
    prompt.selected[index] = normalized == true
    return true
end

function IMTalentPromptApply(player, value, id)
    local prompt = talentApplicationPrompt
    if not talentPromptIsOwner(player, prompt) then return false end
    return finishTalentPrompt(prompt, IMTalent.filterPacket(prompt.packet, prompt.selected))
end

function IMTalentPromptSkip(player, value, id)
    local prompt = talentApplicationPrompt
    if not talentPromptIsOwner(player, prompt) then return false end
    return finishTalentPrompt(prompt, nil)
end

function IMTalent.requestApplication(packet, playerColor, onApply)
    if type(onApply) ~= "function" then return false, "callback_missing" end
    -- Пока выбран один бросок, никакой второй не должен обходить блокировку,
    -- даже если для него нет талантов или режим был изменён внешним кодом.
    if talentApplicationPrompt ~= nil then return false, "prompt_already_open" end
    local mode = IMTalent.getAutomationMode()
    if mode == "off" then
        local ok = pcall(onApply, nil)
        return ok, ok and nil or "continuation_failed"
    end
    if type(packet) ~= "table" or packet.disabled == true
        or type(packet.effects) ~= "table" or #packet.effects == 0 then
        local ok = pcall(onApply, packet)
        return ok, ok and nil or "continuation_failed"
    end
    local requiresChoice = false
    for _, effect in ipairs(packet.effects) do
        if effect.situational then requiresChoice = true; break end
    end
    if mode == "auto" and not requiresChoice then
        local ok = pcall(onApply, packet)
        return ok, ok and nil or "continuation_failed"
    end
    if type(getPlayerObject) ~= "function" or getPlayerObject(playerColor) == nil or not talentPromptSeat(playerColor) then
        if type(notifyPlayerOrAll) == "function" then
            notifyPlayerOrAll(packet._stunReactionToken == TALENT_PRIVATE.stunReaction.token
                and "Не удалось определить игрока для выбора «Живучего». Проверка не запущена; Оглушение сохраняется."
                or "Не удалось определить игрока для выбора талантов. Бросок продолжен без их эффектов.",
                playerColor, {1,0.8,0.3})
        end
        local ok = pcall(onApply, nil)
        return ok, ok and nil or "continuation_failed"
    end

    local prompt = {
        playerColor = playerColor,
        packet = packet,
        selected = {},
        onApply = onApply,
    }
    for index = 1, #packet.effects do prompt.selected[index] = not packet.effects[index].situational end
    local xml = buildTalentPromptXml(prompt)
    local ok, result = pcall(IM_S1_Fields.showPrompt, xml)
    if not ok or result == false then
        clearTalentPromptUi()
        if type(notifyPlayerOrAll) == "function" then
            notifyPlayerOrAll(packet._stunReactionToken == TALENT_PRIVATE.stunReaction.token
                and "Не удалось открыть выбор «Живучего». Проверка не запущена; Оглушение сохраняется."
                or "Не удалось открыть список талантов. Бросок продолжен без эффектов талантов.",
                playerColor, {1,0.8,0.3})
        end
        local continued, continuationError = pcall(onApply, nil)
        return continued, continued and nil or tostring(continuationError or "continuation_failed")
    end

    talentApplicationPrompt = prompt
    -- Диалог остаётся одним целым; по тайм-ауту безопасно продолжаем без талантов,
    -- чтобы асинхронный запрос листа №2 не завис навсегда.
    pcall(function()
        Wait.time(function()
            if talentApplicationPrompt == prompt then
                talentApplicationPrompt = nil
                clearTalentPromptUi()
                if type(notifyPlayerOrAll) == "function" then
                    notifyPlayerOrAll(prompt.packet.promptTimeoutMessage
                        or "Время выбора талантов истекло. Бросок продолжается без эффектов талантов.",
                        prompt.playerColor, {1,0.8,0.3})
                end
                local continued, continuationError = pcall(prompt.onApply, nil)
                if not continued and type(reportSheet1Error) == "function" then
                    reportSheet1Error("IMTalent grouped prompt / timeout", continuationError)
                end
                if type(TALENT_PRIVATE.stunReaction.drain) == "function" then pcall(TALENT_PRIVATE.stunReaction.drain) end
            end
        end, 75)
    end)
    return true
end

-- Runtime сохраняет только состояния и остатки ресурсов. Резервы конкретных
-- бросков находятся в локальных таблицах модуля и никогда не сериализуются.
function IMTalent.normalizeRuntime(runtime)
    local clean = {active = {}, resources = {}}
    if IMMASTER_MODE == true or type(runtime) ~= "table" then return clean end

    if type(runtime.active) == "table" then
        for talentId, entry in pairs(runtime.active) do
            if type(talentId) == "string"
                and talentId:match("^[a-z0-9][a-z0-9_%-]*$") ~= nil
                and type(entry) == "table"
                and TALENT_LIFECYCLE_EVENTS[entry.expiresOn] == true then
                local filter = TALENT_PRIVATE.talentNormalizeContextFilter(entry.contextFilter)
                if filter ~= nil then
                    local stored = {expiresOn = entry.expiresOn}
                    if next(filter) ~= nil then stored.contextFilter = filter end
                    clean.active[talentId] = stored
                end
            end
        end
    end

    if type(runtime.resources) == "table" then
        for resourceId, entry in pairs(runtime.resources) do
            if type(resourceId) == "string"
                and resourceId:match("^[a-z0-9][a-z0-9_%-]*$") ~= nil
                and type(entry) == "table"
                and TALENT_PRIVATE.talentNonNegativeInteger(entry.remaining) then
                clean.resources[resourceId] = {remaining = entry.remaining}
            end
        end
    end
    return clean
end

function IMTalent.setResourceRemaining(resourceId, remaining)
    if IMMASTER_MODE == true or type(sheetState) ~= "table"
        or type(resourceId) ~= "string"
        or resourceId:match("^[a-z0-9][a-z0-9_%-]*$") == nil
        or not TALENT_PRIVATE.talentNonNegativeInteger(remaining) then
        return false, "invalid_resource"
    end
    sheetState.talentRuntime = IMTalent.normalizeRuntime(sheetState.talentRuntime)
    local reserved = TALENT_RESERVED_RESOURCES[resourceId] or 0
    if remaining < reserved then return false, "resource_reserved" end
    sheetState.talentRuntime.resources[resourceId] = {remaining = remaining}
    if type(updateSave) == "function" then updateSave() end
    return true
end

function IMTalent.setActiveState(talentId, state)
    if IMMASTER_MODE == true or type(sheetState) ~= "table"
        or type(talentId) ~= "string"
        or talentId:match("^[a-z0-9][a-z0-9_%-]*$") == nil
        or type(IMTalent.validRecords) ~= "table" or IMTalent.validRecords[talentId] == nil
        or type(state) ~= "table"
        or TALENT_LIFECYCLE_EVENTS[state.expiresOn] ~= true then
        return false
    end
    local filter = TALENT_PRIVATE.talentNormalizeContextFilter(state.contextFilter)
    if filter == nil then return false end
    sheetState.talentRuntime = IMTalent.normalizeRuntime(sheetState.talentRuntime)
    local stored = {expiresOn = state.expiresOn}
    if next(filter) ~= nil then stored.contextFilter = filter end
    sheetState.talentRuntime.active[talentId] = stored
    if type(updateSave) == "function" then updateSave() end
    return true
end

function IMTalent.clearActiveState(talentId)
    if type(sheetState) ~= "table" or type(sheetState.talentRuntime) ~= "table"
        or type(sheetState.talentRuntime.active) ~= "table" then return false end
    if sheetState.talentRuntime.active[talentId] == nil then return false end
    sheetState.talentRuntime.active[talentId] = nil
    if type(updateSave) == "function" then updateSave() end
    return true
end

function TALENT_PRIVATE.talentEventMatchesFilter(filter, context)
    if type(filter) ~= "table" or next(filter) == nil then return true end
    if type(context) ~= "table" then return false end
    for key, expected in pairs(filter) do
        if context[key] == nil or type(context[key]) ~= type(expected) or context[key] ~= expected then
            return false
        end
    end
    return true
end

function TALENT_PRIVATE.talentExpireStates(event, rawContext)
    if TALENT_LIFECYCLE_EVENTS[event] ~= true or type(sheetState) ~= "table" then return 0 end
    if type(sheetState.talentRuntime) ~= "table" then
        sheetState.talentRuntime = {active = {}, resources = {}}
    end
    if type(sheetState.talentRuntime.active) ~= "table" then sheetState.talentRuntime.active = {} end
    local context = type(rawContext) == "table" and rawContext._talentContext == TALENT_CONTEXT_TOKEN
        and rawContext or IMTalent.buildContext(rawContext)
    local removed = 0
    for talentId, entry in pairs(sheetState.talentRuntime.active) do
        if event == "manual_reset"
            or (entry.expiresOn == event and TALENT_PRIVATE.talentEventMatchesFilter(entry.contextFilter, context)) then
            sheetState.talentRuntime.active[talentId] = nil
            removed = removed + 1
        end
    end
    return removed
end

function IMTalent.onEvent(event, context)
    if IMMASTER_MODE == true then return 0 end
    local removed = TALENT_PRIVATE.talentExpireStates(event, context)
    if removed > 0 and type(updateSave) == "function" then updateSave() end
    return removed
end

function IMTalent.resetTransient()
    TALENT_ACTION_RESERVATIONS = {}
    TALENT_RESERVED_RESOURCES = {}
    talentApplicationPrompt = nil
    clearTalentPromptUi()
end

function TALENT_PRIVATE.talentReleaseReservation(packet, finalStatus)
    if type(packet) ~= "table" or packet._talentPacketToken ~= TALENT_PACKET_TOKEN then return false end
    local actionId = packet.actionId
    local reservation = TALENT_ACTION_RESERVATIONS[actionId]
    if reservation == nil or reservation.packet ~= packet or packet._transactionState ~= "reserved" then
        return false
    end
    for resourceId, amount in pairs(reservation.costs) do
        local nextReserved = (TALENT_RESERVED_RESOURCES[resourceId] or 0) - amount
        TALENT_RESERVED_RESOURCES[resourceId] = nextReserved > 0 and nextReserved or nil
    end
    TALENT_ACTION_RESERVATIONS[actionId] = nil
    packet._transactionState = finalStatus
    return true
end

function IMTalent.reserveAction(packet)
    if IMMASTER_MODE == true then return false, "master_mode_disabled" end
    if type(sheetState) ~= "table" or type(packet) ~= "table"
        or packet._talentPacketToken ~= TALENT_PACKET_TOKEN
        or type(packet.actionId) ~= "string" or packet.actionId == ""
        or type(packet.pendingConsumption) ~= "table"
        or packet._transactionState ~= nil then
        return false, "invalid_packet"
    end
    sheetState.talentRuntime = IMTalent.normalizeRuntime(sheetState.talentRuntime)

    local costs = {}
    local length = TALENT_PRIVATE.talentArrayLength(packet.pendingConsumption)
    if length == nil then return false, "invalid_consumption" end
    for i = 1, length do
        local cost = packet.pendingConsumption[i]
        if type(cost) ~= "table" or type(cost.resourceId) ~= "string"
            or cost.resourceId:match("^[a-z0-9][a-z0-9_%-]*$") == nil
            or not TALENT_PRIVATE.talentNonNegativeInteger(cost.amount) or cost.amount <= 0 then
            return false, "invalid_consumption"
        end
        costs[cost.resourceId] = (costs[cost.resourceId] or 0) + cost.amount
    end

    if TALENT_ACTION_RESERVATIONS[packet.actionId] ~= nil then return false, "duplicate_action" end
    local ids = TALENT_PRIVATE.talentSortedKeys(costs)
    for i = 1, #ids do
        local resourceId = ids[i]
        local resource = sheetState.talentRuntime.resources[resourceId]
        local remaining = type(resource) == "table" and resource.remaining or nil
        local alreadyReserved = TALENT_RESERVED_RESOURCES[resourceId] or 0
        if not TALENT_PRIVATE.talentNonNegativeInteger(remaining) or remaining - alreadyReserved < costs[resourceId] then
            return false, "insufficient_resource"
        end
    end

    for i = 1, #ids do
        local resourceId = ids[i]
        TALENT_RESERVED_RESOURCES[resourceId] = (TALENT_RESERVED_RESOURCES[resourceId] or 0) + costs[resourceId]
    end
    TALENT_ACTION_RESERVATIONS[packet.actionId] = {packet = packet, costs = costs}
    packet._transactionState = "reserved"
    return true
end

function TALENT_PRIVATE.talentIsValidPhysicalResult(result)
    if type(result) ~= "table" then return false end
    local tens, units, value = result.tens, result.units, result.value
    if not TALENT_PRIVATE.talentNonNegativeInteger(tens) or tens > 9
        or not TALENT_PRIVATE.talentNonNegativeInteger(units) or units > 9 then
        return false
    end
    local expectedValue = tens * 10 + units
    if expectedValue == 0 then expectedValue = 100 end -- натуральное 00
    return TALENT_PRIVATE.talentNonNegativeInteger(value) and value <= 100
        and value == expectedValue
end

function IMTalent.releaseAction(packet)
    return TALENT_PRIVATE.talentReleaseReservation(packet, "released")
end

function IMTalent.commitAction(packet, result)
    if not TALENT_PRIVATE.talentIsValidPhysicalResult(result) or type(packet) ~= "table"
        or packet._talentPacketToken ~= TALENT_PACKET_TOKEN
        or packet._transactionState ~= "reserved" then return false end
    local reservation = TALENT_ACTION_RESERVATIONS[packet.actionId]
    if reservation == nil or reservation.packet ~= packet then return false end

    -- Сначала проверяем все остатки, затем списываем атомарно: частичное потребление
    -- нескольких ресурсов одного действия невозможно.
    for resourceId, amount in pairs(reservation.costs) do
        local resource = sheetState.talentRuntime.resources[resourceId]
        if type(resource) ~= "table" or not TALENT_PRIVATE.talentNonNegativeInteger(resource.remaining)
            or resource.remaining < amount then
            TALENT_PRIVATE.talentReleaseReservation(packet, "released")
            return false
        end
    end
    local changed = false
    for resourceId, amount in pairs(reservation.costs) do
        sheetState.talentRuntime.resources[resourceId].remaining =
            sheetState.talentRuntime.resources[resourceId].remaining - amount
        changed = true
    end
    TALENT_PRIVATE.talentReleaseReservation(packet, "committed")

    local context = packet.context
    if TALENT_PRIVATE.talentExpireStates("after_roll", context) > 0 then changed = true end
    if type(context) == "table" and context.action == true
        and TALENT_PRIVATE.talentExpireStates("after_action", context) > 0 then changed = true end
    if changed and type(updateSave) == "function" then updateSave() end
    return true
end

function TALENT_PRIVATE.talentNumber(value)
    if type(value) == "number" then
        if value == value and value ~= math.huge and value ~= -math.huge then return value end
        return nil
    end
    if type(value) == "string" and value ~= "" then return tonumber(value) end
    return nil
end

function TALENT_PRIVATE.talentAddResult(result, group, requirement, reason)
    result[group][#result[group] + 1] = {
        kind = type(requirement) == "table" and requirement.kind or "unknown",
        requirement = requirement,
        reason = reason,
    }
end

function TALENT_PRIVATE.talentFindOwnedTalent(targetId)
    if sheetState == nil or type(sheetState.values) ~= "table" then return nil end
    local ambiguous = false
    for row = 1, IMTalent.ROWS do
        local name = sheetState.values["talent_name_" .. tostring(row)]
        if TALENT_PRIVATE.talentTrim(name) ~= "" then
            local record = IMTalent.findByName(name)
            if record ~= nil and record.id == targetId then return true end
            if record == nil then
                local normalized = IMTalent.normalizeName(name)
                if normalized ~= "" and IMTalent.nameIndex[normalized] == false then ambiguous = true end
            end
        end
    end
    if ambiguous then return nil end
    return false
end

-- «Живучий» использует только специализацию Неустанность именно у навыка Стойкость.
function IMTalent.findStunReactionTarget()
    if type(sheetState) ~= "table" or type(sheetState.specSkills) ~= "table"
        or type(sheetState.values) ~= "table" then return nil, "sheet_state_missing" end
    local targetId = nil
    for row = 1, 10 do
        local suffix = tostring(row)
        if sheetState.specSkills[suffix] == "fortitude"
            and IMTalent.normalizeName(sheetState.values["spec_name_" .. suffix]) == "неустанность" then
            if targetId ~= nil then return nil, "specialization_ambiguous" end
            targetId = "spec_total_" .. suffix
        end
    end
    if targetId == nil then return nil, "specialization_not_found" end
    return targetId
end

function IMTalent.hasTalent(talentId)
    if type(talentId) ~= "string" or talentId == "" then return false end
    return TALENT_PRIVATE.talentFindOwnedTalent(talentId) == true
end

function IMTalent.isStunReactionPending()
    return TALENT_PRIVATE.stunReaction.active == true or #TALENT_PRIVATE.stunReaction.queue > 0
end

function TALENT_PRIVATE.stunReaction.rememberEvent(event)
    local guid = event.guid
    local eventSeq = event.eventSeq
    local highest = TALENT_PRIVATE.stunReaction.highestSeqByGuid[guid] or 0
    -- Sheet 2 emits strictly increasing generations. Reject old/out-of-order
    -- deliveries as well as exact replays without a bounded cache window.
    if eventSeq <= highest then return false end
    TALENT_PRIVATE.stunReaction.highestSeqByGuid[guid] = eventSeq
    return true
end

function TALENT_PRIVATE.stunReaction.notify(message, playerColor)
    if type(notifyPlayerOrAll) == "function" then
        pcall(notifyPlayerOrAll, message, playerColor, {1,0.8,0.3})
    elseif type(notifyInfo) == "function" then
        pcall(notifyInfo, message, playerColor, {1,0.8,0.3})
    end
end

function TALENT_PRIVATE.stunReaction.removeGeneration(event)
    local linked = type(getLinkedSheet2) == "function" and getLinkedSheet2() or nil
    if linked == nil then
        TALENT_PRIVATE.stunReaction.notify("Связанный лист №2 недоступен. Оглушение не снято.", event.playerColor)
        return false
    end
    local guidOk, ownGuid = pcall(function() return self.getGUID() end)
    if not guidOk or type(ownGuid) ~= "string" or ownGuid == "" then
        TALENT_PRIVATE.stunReaction.notify("Не удалось подтвердить лист персонажа. Оглушение не снято.", event.playerColor)
        return false
    end
    local callOk, response = pcall(function()
        return linked.call("IM_S2_removeStunnedCondition", {
            guid = ownGuid, conditionId = event.conditionId, eventSeq = event.eventSeq,
        })
    end)
    if not callOk or type(response) ~= "table" or response.ok ~= true then
        if type(reportSheet1Error) == "function" then
            pcall(reportSheet1Error, "IM_S2_removeStunnedCondition", callOk and response or response)
        end
        TALENT_PRIVATE.stunReaction.notify("Не удалось подтвердить снятие Оглушения на листе №2. Состояние сохранено.", event.playerColor)
        return false
    end
    if response.stale == true then
        TALENT_PRIVATE.stunReaction.notify("Оглушение изменилось во время проверки. Новое состояние не снято.", event.playerColor)
        return false
    end
    return response.removed == true
end

function TALENT_PRIVATE.stunReaction.finish(event, result)
    local rollResult = type(result) == "table" and result.result or nil
    if type(result) == "table" and result.started == true and type(rollResult) == "table"
        and rollResult.success == true and result.error == nil then
        TALENT_PRIVATE.stunReaction.removeGeneration(event)
    elseif type(result) == "table" and result.error ~= nil then
        TALENT_PRIVATE.stunReaction.notify("Проверка «Живучего» не завершилась. Оглушение сохраняется.", event.playerColor)
    end
end

TALENT_PRIVATE.stunReaction.drain = function()
    if TALENT_PRIVATE.stunReaction.active == true or talentApplicationPrompt ~= nil then return false end
    local event = table.remove(TALENT_PRIVATE.stunReaction.queue, 1)
    if event == nil then return false end
    TALENT_PRIVATE.stunReaction.active = true
    local released = false
    local function release()
        if released then return end
        released = true
        TALENT_PRIVATE.stunReaction.active = false
        if type(TALENT_PRIVATE.stunReaction.drain) == "function" then pcall(TALENT_PRIVATE.stunReaction.drain) end
    end

    -- Повторно проверяем режим, владение и строку специализации: очередь могла ждать диалог.
    if IMTalent.getAutomationMode() == "off" or not IMTalent.hasTalent("talent_088") then
        release()
        return false
    end
    local targetId, targetError = IMTalent.findStunReactionTarget()
    if targetId == nil then
        TALENT_PRIVATE.stunReaction.notify("Для «Живучего» нужна ровно одна специализация «Неустанность» у навыка Стойкость. Оглушение сохраняется.",
            event.playerColor)
        release()
        return false
    end

    local packet = {
        _talentPacketToken = TALENT_PACKET_TOKEN,
        _stunReactionToken = TALENT_PRIVATE.stunReaction.token,
        promptTitle = "Талант «Живучий»",
        promptDescription = "При новом Оглушении можно пройти среднюю проверку Стойкости (Неустанность) +0. При отказе Оглушение сохраняется.",
        promptApplyLabel = "Пройти проверку",
        promptSkipLabel = "Отказаться",
        promptTimeoutMessage = "Время выбора «Живучего» истекло. Проверка не запущена; Оглушение сохраняется.",
        effects = {{kind="manual_reaction", talentId="talent_088", talentName="Живучий",
            displayLabel="Стойкость (Неустанность), средняя (+0)"}},
    }
    local accepted, requestError = IMTalent.requestApplication(packet, event.playerColor, function(selectedPacket)
        if selectedPacket == nil then
            release()
            return
        end
        local callOk, callError = pcall(function()
            performPercentileTest("Живучий — Стойкость (Неустанность), средняя (+0)", targetId,
                event.playerColor, {
                    skill = "fortitude",
                    specialization = "Неустанность",
                    disableTalentEffects = true,
                    ignorePendingRollModifiers = true,
                    category = "resistance",
                    fearSourceRelated = false,
                    onComplete = function(result)
                        local finishOk, finishError = pcall(TALENT_PRIVATE.stunReaction.finish, event, result)
                        if not finishOk and type(reportSheet1Error) == "function" then
                            pcall(reportSheet1Error, "Живучий / результат проверки", finishError)
                        end
                        release()
                    end,
                })
        end)
        if not callOk then
            TALENT_PRIVATE.stunReaction.notify("Не удалось запустить проверку «Живучего». Оглушение сохраняется.", event.playerColor)
            release()
            if type(reportSheet1Error) == "function" then
                pcall(reportSheet1Error, "Живучий / запуск проверки", callError)
            end
        end
    end)
    if not accepted then
        if requestError ~= "prompt_already_open" then
            TALENT_PRIVATE.stunReaction.notify("Не удалось запросить проверку «Живучего». Оглушение сохраняется.", event.playerColor)
        end
        release()
        return false
    end
    return true
end

function IMTalent.handleStunnedEvent(event)
    if IMMASTER_MODE == true then return {ok=true, ignored=true, reason="master_mode"} end
    if type(event) ~= "table" or type(sheetState) ~= "table"
        or type(sheetState.linkedSheet2Guid) ~= "string" or sheetState.linkedSheet2Guid == ""
        or event.guid ~= sheetState.linkedSheet2Guid then
        return {ok=false, error="unregistered_sheet2"}
    end
    local eventSeq = event.eventSeq
    local conditionId = event.conditionId
    if event.kind ~= "stunned" or type(conditionId) ~= "string" or conditionId == ""
        or #conditionId > 96 or type(eventSeq) ~= "number" or eventSeq ~= math.floor(eventSeq)
        or eventSeq < 1 or eventSeq > 1000000000000
        or event.eventId ~= event.guid .. ":stunned:" .. tostring(eventSeq) then
        return {ok=false, error="invalid_stunned_event"}
    end
    if not TALENT_PRIVATE.stunReaction.rememberEvent(event) then
        return {ok=true, duplicate=true, queued=false}
    end
    if IMTalent.getAutomationMode() == "off" then
        return {ok=true, ignored=true, reason="mode_off"}
    end
    if not IMTalent.hasTalent("talent_088") then
        return {ok=true, ignored=true, reason="talent_not_owned"}
    end
    local targetId, targetError = IMTalent.findStunReactionTarget()
    if targetId == nil then
        TALENT_PRIVATE.stunReaction.notify("Для «Живучего» нужна ровно одна специализация «Неустанность» у навыка Стойкость. Оглушение сохраняется.",
            event.playerColor)
        return {ok=true, ignored=true, reason=targetError or "specialization_not_found"}
    end
    if #TALENT_PRIVATE.stunReaction.queue >= TALENT_PRIVATE.stunReaction.queueLimit then
        return {ok=false, error="reaction_queue_full"}
    end
    TALENT_PRIVATE.stunReaction.queue[#TALENT_PRIVATE.stunReaction.queue + 1] = {
        guid = event.guid, conditionId = conditionId, eventSeq = eventSeq,
        eventId = event.eventId, severity = event.severity,
        playerColor = type(event.playerColor) == "string" and event.playerColor or nil,
    }
    local active = TALENT_PRIVATE.stunReaction.active == true
    pcall(TALENT_PRIVATE.stunReaction.drain)
    return {ok=true, queued=true, pending=IMTalent.isStunReactionPending(), waiting=active}
end

function TALENT_PRIVATE.talentEvaluateRequirement(requirement)
    if not TALENT_PRIVATE.talentRequirementShapeIsKnown(requirement) then
        return false, "unknown", "unsupported_or_invalid_requirement"
    end

    local kind = requirement.kind
    if kind == "manual_review" then
        return false, "unknown", "manual_review_required"
    elseif kind == "any_of" then
        local hasUnknown = false
        for i = 1, #requirement.options do
            local passed, group = TALENT_PRIVATE.talentEvaluateRequirement(requirement.options[i])
            if passed then return true, "fulfilled", "fulfilled" end
            if group == "unknown" then hasUnknown = true end
        end
        if hasUnknown then return false, "unknown", "alternative_unresolved" end
        return false, "missing", "no_alternative_fulfilled"
    elseif kind == "attribute" then
        local value = nil
        if type(getDisplayValueById) == "function" then
            value = TALENT_PRIVATE.talentNumber(getDisplayValueById("cur_" .. requirement.attribute))
        end
        if value == nil then return false, "unknown", "attribute_value_missing" end
        if requirement.min ~= nil and value < requirement.min then
            return false, "missing", "attribute_below_minimum"
        end
        if requirement.max ~= nil and value > requirement.max then
            return false, "missing", "attribute_above_maximum"
        end
        return true, "fulfilled", "fulfilled"
    elseif kind == "skill_advancement" then
        local value = TALENT_PRIVATE.talentNumber(sheetState.values["adv_" .. requirement.skill])
        if value == nil then return false, "unknown", "skill_advancement_missing" end
        if requirement.min ~= nil and value < requirement.min then
            return false, "missing", "skill_advancement_below_minimum"
        end
        if requirement.max ~= nil and value > requirement.max then
            return false, "missing", "skill_advancement_above_maximum"
        end
        return true, "fulfilled", "fulfilled"
    elseif kind == "specialization" then
        local requiredName = IMTalent.normalizeName(requirement.name)
        local sameNameWrongSkill, missingSkill = false, false
        for row = 1, 10 do
            local suffix = tostring(row)
            local specName = sheetState.values["spec_name_" .. suffix]
            if IMTalent.normalizeName(specName) == requiredName then
                local specSkill = type(sheetState.specSkills) == "table" and sheetState.specSkills[suffix] or nil
                if requirement.skill == nil or specSkill == requirement.skill then return true, "fulfilled", "fulfilled" end
                if specSkill == nil then missingSkill = true else sameNameWrongSkill = true end
            end
        end
        if missingSkill then return false, "unknown", "specialization_skill_missing" end
        return false, "missing", sameNameWrongSkill and "specialization_skill_mismatch"
            or "specialization_missing"
    elseif kind == "specialization_advancement" then
        local found, unknownValue, enough = false, false, false
        local matchingNameWrongSkill, matchingNameMissingSkill = false, false
        local requiredName = requirement.name ~= nil and IMTalent.normalizeName(requirement.name) or nil
        for row = 1, 10 do
            local suffix = tostring(row)
            local specName = TALENT_PRIVATE.talentTrim(sheetState.values["spec_name_" .. suffix])
            local specNameMatches = specName ~= ""
                and (requiredName == nil or IMTalent.normalizeName(specName) == requiredName)
            if specNameMatches then
                local specSkill = type(sheetState.specSkills) == "table"
                    and sheetState.specSkills[suffix] or nil
                if specSkill == requirement.skill then
                    found = true
                    local value = TALENT_PRIVATE.talentNumber(sheetState.values["spec_adv_" .. suffix])
                    if value == nil then unknownValue = true
                    elseif value >= requirement.min then enough = true end
                elseif specSkill == nil then
                    matchingNameMissingSkill = true
                else
                    matchingNameWrongSkill = true
                end
            end
        end
        if enough then return true, "fulfilled", "fulfilled" end
        if unknownValue or matchingNameMissingSkill then
            return false, "unknown", "specialization_advancement_missing"
        end
        if found then return false, "missing", "specialization_advancement_below_minimum" end
        if matchingNameWrongSkill then return false, "missing", "specialization_skill_mismatch" end
        if requirement.name ~= nil then
            return false, "missing", "specialization_missing"
        end
        return false, "missing", "specialization_for_skill_missing"
    elseif kind == "talent" or kind == "incompatible_talent" then
        if IMTalent.validRecords == nil or IMTalent.validRecords[requirement.talentId] == nil then
            return false, "unknown", "referenced_talent_definition_missing"
        end
        local present = TALENT_PRIVATE.talentFindOwnedTalent(requirement.talentId)
        if present == nil then return false, "unknown", "owned_talent_ambiguous" end
        if kind == "talent" and present == true then return true, "fulfilled", "fulfilled" end
        if kind == "talent" then return false, "missing", "prerequisite_talent_missing" end
        if present == true then return false, "conflicts", "incompatible_talent_present" end
        return true, "fulfilled", "fulfilled"
    end
    return false, "unknown", "unsupported_or_invalid_requirement"
end

function IMTalent.checkRequirements(talentId)
    local record = type(talentId) == "table" and talentId or
        (IMTalent.validRecords ~= nil and IMTalent.validRecords[talentId] or nil)
    local result = {
        talentId = record ~= nil and record.id or talentId,
        status = "unknown", fulfilled = {}, missing = {}, conflicts = {}, unknown = {},
    }
    if record == nil then
        TALENT_PRIVATE.talentAddResult(result, "unknown", nil, "talent_definition_missing")
        return result
    end
    if record.requirementsDeclared == false then
        TALENT_PRIVATE.talentAddResult(result, "unknown", {kind = "source"}, "requirements_not_declared")
        result.status = "unspecified"
        return result
    end
    if sheetState == nil or type(sheetState.values) ~= "table" then
        TALENT_PRIVATE.talentAddResult(result, "unknown", nil, "sheet_state_missing")
        return result
    end

    local requirements = record.requirements
    local requirementCount = TALENT_PRIVATE.talentArrayLength(requirements)
    if requirementCount == nil then
        TALENT_PRIVATE.talentAddResult(result, "unknown", nil, "requirements_invalid")
        return result
    end

    for requirementIndex = 1, requirementCount do
        local requirement = requirements[requirementIndex]
        local passed, group, reason = TALENT_PRIVATE.talentEvaluateRequirement(requirement)
        if passed then
            result.fulfilled[#result.fulfilled + 1] = {kind = requirement.kind, requirement = requirement}
        else
            TALENT_PRIVATE.talentAddResult(result, group, requirement, reason)
        end
    end

    if #result.unknown > 0 then
        result.status = "unknown"
    elseif #result.missing > 0 or #result.conflicts > 0 then
        result.status = "not_met"
    else
        result.status = "fulfilled"
    end
    return result
end

local TALENT_REQUIREMENT_REASON_TEXT = {
    attribute_value_missing = "значение характеристики недоступно",
    attribute_below_minimum = "характеристика ниже требуемого значения",
    attribute_above_maximum = "характеристика выше допустимого значения",
    skill_advancement_missing = "не заполнено число улучшений навыка",
    skill_advancement_below_minimum = "улучшений навыка меньше требуемого числа",
    skill_advancement_above_maximum = "улучшений навыка больше допустимого числа",
    specialization_skill_missing = "для специализации не выбран навык",
    specialization_skill_mismatch = "у специализации выбран другой навык",
    specialization_missing = "требуемая специализация не найдена",
    specialization_advancement_missing = "не заполнено число улучшений специализации",
    specialization_advancement_below_minimum = "улучшений специализации меньше требуемого числа",
    specialization_for_skill_missing = "нет специализации для требуемого навыка",
    no_alternative_fulfilled = "ни один из допустимых вариантов не выполнен",
    alternative_unresolved = "невозможно проверить один или несколько вариантов",
    manual_review_required = "требуется ручная проверка по исходному правилу",
    requirements_not_declared = "в источнике отдельный блок требований не указан",
    prerequisite_talent_missing = "не найден обязательный талант",
    incompatible_talent_present = "обнаружен несовместимый талант",
    owned_talent_ambiguous = "название другого таланта неоднозначно",
    referenced_talent_definition_missing = "определение связанного таланта отсутствует",
    unsupported_or_invalid_requirement = "тип или данные требования не поддерживаются",
    requirements_invalid = "структура требований повреждена",
    talent_definition_missing = "определение таланта отсутствует",
    sheet_state_missing = "данные листа недоступны",
}
local TALENT_REQUIREMENT_KIND_TEXT = {
    attribute = "характеристика",
    skill_advancement = "улучшение навыка",
    specialization = "специализация",
    specialization_advancement = "улучшение специализации",
    talent = "обязательный талант",
    incompatible_talent = "несовместимость",
    any_of = "один из вариантов",
    manual_review = "ручная проверка",
    source = "источник",
}

function TALENT_PRIVATE.talentRequirementStatusText(result, detailed)
    if result == nil then return "" end
    if result.status == "fulfilled" then return "Требования: выполнены." end
    if result.status == "unspecified" then
        return "Требования: отдельный блок в источнике не указан; автоматическая проверка не выполнялась."
    end
    local parts = {}
    if #result.missing > 0 then parts[#parts + 1] = "не выполнено: " .. tostring(#result.missing) end
    if #result.conflicts > 0 then parts[#parts + 1] = "несовместимость: " .. tostring(#result.conflicts) end
    if #result.unknown > 0 then parts[#parts + 1] = "не удалось проверить: " .. tostring(#result.unknown) end
    if not detailed then
        return "Требования: " .. (#parts > 0 and table.concat(parts, "; ") or "статус неизвестен") .. "."
    end
    local lines = {}
    for _, item in ipairs(result.missing) do
        lines[#lines + 1] = "Не выполнено (" .. tostring(TALENT_REQUIREMENT_KIND_TEXT[item.kind] or item.kind)
            .. "): " .. tostring(TALENT_REQUIREMENT_REASON_TEXT[item.reason] or "условие не выполнено")
    end
    for _, item in ipairs(result.conflicts) do
        lines[#lines + 1] = "Несовместимость (" .. tostring(TALENT_REQUIREMENT_KIND_TEXT[item.kind] or item.kind)
            .. "): " .. tostring(TALENT_REQUIREMENT_REASON_TEXT[item.reason] or "условие несовместимо")
    end
    for _, item in ipairs(result.unknown) do
        local line = "Требование не проверено (" .. tostring(TALENT_REQUIREMENT_KIND_TEXT[item.kind] or item.kind)
            .. "): " .. tostring(TALENT_REQUIREMENT_REASON_TEXT[item.reason] or "данных недостаточно")
        local sourceText = type(item.requirement) == "table" and item.requirement.sourceText or nil
        if TALENT_PRIVATE.talentNonEmptyString(sourceText) then
            line = line .. ". Источник: " .. sourceText
        end
        lines[#lines + 1] = line
    end
    return #lines > 0 and ("Требования к приобретению:\n" .. table.concat(lines, "\n")) or ""
end

function IMTalent.notifyRequirements(row, playerColor)
    if playerColor == nil then return false end
    local details = IMTalent.getRowDetails(row)
    if details == nil or details.talent == nil then return false end
    local result = IMTalent.checkRequirements(details.talentId)
    if result.status == "fulfilled" then return false end
    local title = details.name ~= "" and details.name or "Талант без названия"
    local message = title .. ": " .. TALENT_PRIVATE.talentRequirementStatusText(result, false)
    notifyInfo(message, playerColor, {1, 0.75, 0.3})
    return true
end

IMTalent.rebuildIndex()

function TALENT_PRIVATE.getTalentText(row)
    if sheetState == nil or type(sheetState.values) ~= "table" then
        return "", ""
    end
    local suffix = tostring(row)
    local name = tostring(sheetState.values["talent_name_" .. suffix] or "")
    local effect = tostring(sheetState.values["talent_effect_" .. suffix] or "")
    return TALENT_PRIVATE.talentTrim(name), effect
end

function IMTalent.getRowDetails(row)
    row = tonumber(row)
    if row == nil or row < 1 or row > IMTalent.ROWS then return nil end
    local name, effect = TALENT_PRIVATE.getTalentText(row)
    local record, reason = IMTalent.findByName(name)
    local hasEffect = TALENT_PRIVATE.talentTrim(effect) ~= ""
    local summary = hasEffect and effect or (record and tostring(record.summary or "") or "")
    local descriptionAvailable = record ~= nil
        and type(record.description) == "string" and TALENT_PRIVATE.talentTrim(record.description) ~= ""

    return {
        row = row,
        name = name,
        effect = effect,
        talent = record,
        talentId = record and record.id or nil,
        lookupStatus = reason,
        summary = summary,
        description = descriptionAvailable and record.description or nil,
        descriptionAvailable = descriptionAvailable,
        automationStatus = record and record.automationStatus or nil,
        automationNote = record and record.automationNote or nil,
        manualEffects = record and record.manualEffects or nil,
    }
end

function TALENT_PRIVATE.isTalentActive(row)
    local name, effect = TALENT_PRIVATE.getTalentText(row)
    return name ~= "" or TALENT_PRIVATE.talentTrim(effect) ~= ""
end

function TALENT_PRIVATE.getTalentTitle(name)
    return name ~= "" and name or "Талант без названия"
end

function TALENT_PRIVATE.getTalentEffect(effect)
    return TALENT_PRIVATE.talentTrim(effect) ~= "" and effect or "Краткая выжимка не заполнена."
end

function IMTalent.buttonParams(row)
    if not TALENT_PRIVATE.isTalentActive(row) then
        return {
            label = "",
            tooltip = "",
            color = IMTalent.COLOR_HIDDEN,
            font_color = IMTalent.COLOR_HIDDEN,
            scale = IMTalent.SCALE_HIDDEN,
        }, "hidden"
    end

    local details = IMTalent.getRowDetails(row)
    local tooltip = TALENT_PRIVATE.getTalentTitle(details.name) .. "\n"
    if details.descriptionAvailable then
        -- Подсказка i показывает полный исходный текст из каталога «Таланты 93»,
        -- а не редактируемую короткую выжимку talent_effect_N.
        tooltip = tooltip .. details.description
            .. "\n\nЛКМ — полное описание в общий чат; ПКМ — только вам."
    else
        tooltip = tooltip .. TALENT_PRIVATE.getTalentEffect(details.summary)
            .. "\n\nЛКМ — полное описание в общий чат; ПКМ — только вам."
        if details.talent == nil then
            if details.lookupStatus == "ambiguous" then
                tooltip = tooltip .. "\nИмя неоднозначно: совпадает с несколькими записями справочника."
            else
                tooltip = tooltip .. "\nТалант не распознан: нет точного совпадения в справочнике."
            end
        else
            tooltip = tooltip .. "\nПолное описание пока не внесено в справочник."
        end
    end
    if details.talent ~= nil then
        local requirements = IMTalent.checkRequirements(details.talentId)
        tooltip = tooltip .. "\n" .. TALENT_PRIVATE.talentRequirementStatusText(requirements, false)
        if TALENT_PRIVATE.talentNonEmptyString(details.automationNote) then
            local automationLabel = details.automationStatus == "partial"
                and "Автоматизация эффекта — частично: " or "Автоматизация эффекта: "
            tooltip = tooltip .. "\n" .. automationLabel .. details.automationNote
        end
    end

    return {
        label = "i",
        tooltip = tooltip,
        color = buttonColor,
        font_color = buttonFontColor,
        scale = buttonScale,
    }, "visible\31" .. tooltip
end

function IMTalent.updateButton(row)
    row = tonumber(row)
    if row == nil or row < 1 or row > IMTalent.ROWS then return false end

    local key = "talent_info:" .. tostring(row)
    if UI == nil or UI.buttons == nil or UI.buttons[key] == nil then return false end

    local params, signature = IMTalent.buttonParams(row)
    if IMTalent.shown[row] == signature then return true end

    local updated = editButtonByKey(key, params)
    if updated then IMTalent.shown[row] = signature end
    return updated
end

-- Обновляет только ту строку, к которой относится изменённое поле.
function IMTalent.refreshForField(id)
    if type(id) ~= "string" then return false end
    local row = id:match("^talent_name_(%d+)$")
    if row == nil then row = id:match("^talent_effect_(%d+)$") end
    if row == nil then return false end
    return IMTalent.updateButton(tonumber(row))
end

function IMTalent.describe(row, playerColor, privateOnly)
    row = tonumber(row)
    if row == nil or row < 1 or row > IMTalent.ROWS then return nil end
    if privateOnly == true and getPlayerObject(playerColor) == nil then return nil end

    local details = IMTalent.getRowDetails(row)
    if details == nil or not TALENT_PRIVATE.isTalentActive(row) then
        IMTalent.updateButton(row)
        return nil
    end

    local message = formatRollHeader(playerColor) .. "\n[b]" .. TALENT_PRIVATE.getTalentTitle(details.name) .. "[/b]"
    if details.descriptionAvailable then
        message = message .. "\n" .. details.description
    else
        message = message .. "\nПолное описание этого таланта не внесено в справочник."
    end
    if details.talent ~= nil then
        local requirementText = TALENT_PRIVATE.talentRequirementStatusText(
            IMTalent.checkRequirements(details.talentId), true
        )
        if requirementText ~= "" and requirementText ~= "Требования: выполнены." then
            message = message .. "\n\n" .. requirementText
        end
    end
    if TALENT_PRIVATE.talentNonEmptyString(details.automationNote) then
        local automationLabel = details.automationStatus == "partial"
            and "Автоматизация эффекта — частично:" or "Автоматизация эффекта:"
        message = message .. "\n\n[b]" .. automationLabel .. "[/b] " .. details.automationNote
    end

    -- ПКМ не использует notifyPlayerOrAll: при отсутствии адресата сообщение
    -- не должно случайно уйти в общий чат.
    if privateOnly == true then
        sendThemedToColor(message, playerColor, getMessageColor())
    else
        sendThemedToAll(message, getMessageColor())
    end
    return message
end

function IMTalent.click(row, playerColor, privateOnly)
    return IMTalent.describe(row, playerColor, privateOnly == true)
end

-- Краткая строка каталога не является источником механики: имя связывает запись
-- с DB, а talent_effect_N остаётся редактируемой выжимкой/заметкой.
function TALENT_PRIVATE.talentShortSummary(value)
    local text = tostring(value or ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    local limit = 55
    if textCharCount(text) <= limit then return text end

    if IM_STR_IS_BYTES ~= true then
        local preview = text:sub(1, limit)
        local lastSpace = preview:match(".*() ")
        if lastSpace ~= nil and lastSpace > 1 then preview = preview:sub(1, lastSpace - 1) end
        return preview:gsub("%s+$", "") .. "…"
    end

    local charCount, cutByte, lastSpace = 0, nil, nil
    for pos = 1, #text do
        local byte = text:byte(pos)
        if byte < 128 or byte >= 192 then
            charCount = charCount + 1
            if byte == 32 then lastSpace = pos end
            if charCount == limit then cutByte = pos end
            if charCount > limit then break end
        end
    end
    local finish = lastSpace or cutByte or #text
    if cutByte ~= nil and finish > cutByte then finish = cutByte end
    return text:sub(1, finish):gsub("%s+$", "") .. "…"
end

function TALENT_PRIVATE.catalogEffectText(record)
    local text = tostring(record.description or "")
    -- В карточке «Требования» отделены от текста эффекта пустой строкой.
    text = text:gsub("^%[b%]Требования:%[/b%][^\r\n]*[\r\n]+", "", 1)
    text = text:gsub("%[/?[biu]%]", "")
    text = text:gsub("[ \t\r\n]+", " "):gsub("^ +", ""):gsub(" +$", "")
    if text ~= "" then return text end
    return tostring(record.summary or "")
end

function IMTalent.restoreCatalogEffects()
    for row = 1, IMTalent.ROWS do
        local name, effect = TALENT_PRIVATE.getTalentText(row)
        if effect:sub(-#"…") == "…" or effect:sub(-3) == "..." then
            local record = IMTalent.findByName(name)
            if record and (effect == TALENT_PRIVATE.talentShortSummary(record.summary)
                or effect == record.summary) then
                sheetState.values["talent_effect_" .. row] = TALENT_PRIVATE.catalogEffectText(record)
            end
        end
    end
end

function TALENT_PRIVATE.rowHasData(row)
    local name, effect = TALENT_PRIVATE.getTalentText(row)
    return name ~= "" or TALENT_PRIVATE.talentTrim(effect) ~= ""
end

function TALENT_PRIVATE.rowFingerprint(row)
    local name, effect = TALENT_PRIVATE.getTalentText(row)
    return name .. "\31" .. effect
end

-- Общий безопасный вызов options dialog для каталога и очистки строк.
function TALENT_PRIVATE.showOptions(playerColor, title, labels, defaultIndex, onPick)
    local player = getPlayerObject(playerColor)
    if player == nil then
        notifyPlayerOrAll("Не удалось открыть список талантов: игрок не определён.", playerColor, {1,0.4,0.3})
        return false
    end
    local ok, err = pcall(function()
        player.showOptionsDialog(title, labels, defaultIndex or 1, function(_, index, callbackColor)
            local selected = tonumber(index)
            if selected == nil or labels[selected] == nil then return end
            local callbackOk, callbackErr = pcall(onPick, selected, callbackColor or playerColor)
            if not callbackOk then
                reportSheet1Error("IMTalent options callback", callbackErr)
                notifyPlayerOrAll("Не удалось выполнить действие с талантом. Подробности записаны в журнал ошибки.",
                    callbackColor or playerColor, {1,0.4,0.3})
            end
        end)
    end)
    if not ok then
        reportSheet1Error("IMTalent.showOptions", err)
        notifyPlayerOrAll("Не удалось открыть список талантов: " .. tostring(err), playerColor, {1,0.4,0.3})
    end
    return ok
end

function IMTalent.catalogGroups(source)
    source = source or "BASE"
    local byLetter, letters = {}, {}
    for _, id in ipairs(TALENT_PRIVATE.talentSortedKeys(IMTalent.validRecords or {})) do
        local record = IMTalent.validRecords[id]
        local name = type(record) == "table" and tostring(record.name or "") or ""
        -- Первая буква извлекается по Unicode code point одинаково для Lua и MoonSharp.
        local letter = name ~= "" and TALENT_PRIVATE.talentFirstCharacter(name) or ""
        if letter ~= "" and (record.source or "BASE") == source then
            if byLetter[letter] == nil then
                byLetter[letter] = {}
                letters[#letters + 1] = letter
            end
            byLetter[letter][#byLetter[letter] + 1] = record
        end
    end
    table.sort(letters)
    local groups = {}
    for _, letter in ipairs(letters) do
        local records = byLetter[letter]
        table.sort(records, function(a, b)
            if a.name == b.name then return (a.sourceOrder or 0) < (b.sourceOrder or 0) end
            return a.name < b.name
        end)
        groups[#groups + 1] = {letter = letter, records = records}
    end
    return groups
end

function IMTalent.writeCatalogRecord(record, row, playerColor)
    if record and record.source and IM_API_catalogSources()[record.source]==false then
        notifyPlayerOrAll("Источник отключён.",playerColor,{1,0.7,0.3})
        return false
    end
    row = tonumber(row)
    if type(record) ~= "table" or row == nil or row < 1 or row > IMTalent.ROWS
        or type(sheetState) ~= "table" or type(sheetState.values) ~= "table" then
        return false, "invalid-record-or-row"
    end
    row = math.floor(row)
    local nameId, effectId = "talent_name_" .. row, "talent_effect_" .. row
    if SHEET_INDEX.textbox[nameId] == nil or SHEET_INDEX.textbox[effectId] == nil then
        return false, "missing-input"
    end

    if syncLiveInputValuesToState ~= nil then
        pcall(syncLiveInputValuesToState)
    end
    local displayName = TALENT_PRIVATE.talentDisplayName(record.name)
    setTextboxValueById(nameId, displayName)
    setTextboxValueById(effectId, TALENT_PRIVATE.catalogEffectText(record))
    if IMTalent.notifyRequirements ~= nil then IMTalent.notifyRequirements(row, playerColor) end
    notifyInfo("Талант «" .. displayName .. "» добавлен в строку " .. row .. ".",
        playerColor, {0.85,0.95,1})
    return true
end

function IMTalent.chooseCatalogRow(record, playerColor)
    if syncLiveInputValuesToState ~= nil then pcall(syncLiveInputValuesToState) end
    local labels, fingerprints, firstFree = {}, {}, nil
    for row = 1, IMTalent.ROWS do
        local name, effect = TALENT_PRIVATE.getTalentText(row)
        fingerprints[row] = TALENT_PRIVATE.rowFingerprint(row)
        if TALENT_PRIVATE.rowHasData(row) then
            local occupiedName = name ~= "" and name or "без названия"
            local shortEffect = TALENT_PRIVATE.talentShortSummary(effect)
            labels[row] = "Строка " .. row .. " — занята: " .. occupiedName
            if shortEffect ~= "" then labels[row] = labels[row] .. " — " .. shortEffect end
        else
            labels[row] = "Строка " .. row .. " — свободна"
            firstFree = firstFree or row
        end
    end

    local displayName = TALENT_PRIVATE.talentDisplayName(record.name)
    TALENT_PRIVATE.showOptions(playerColor,
        "«" .. (displayName ~= "" and displayName or "Талант") .. "» — в какую строку записать?",
        labels, firstFree or 1, function(row, color)
            if TALENT_PRIVATE.rowFingerprint(row) ~= fingerprints[row] then
                notifyPlayerOrAll("Содержимое строки изменилось, пока был открыт список. Выберите строку заново.",
                    color, {1,0.7,0.3})
                return
            end
            local before = fingerprints[row]
            if not TALENT_PRIVATE.rowHasData(row) then
                local written, reason = IMTalent.writeCatalogRecord(record, row, color)
                if not written then
                    notifyPlayerOrAll("Не удалось добавить талант: " .. tostring(reason), color, {1,0.4,0.3})
                end
                return
            end

            local name = TALENT_PRIVATE.getTalentText(row)
            local oldName = name ~= "" and name or "без названия"
            TALENT_PRIVATE.showOptions(color,
                "Строка " .. row .. " занята («" .. oldName .. "»). Заменить её на «" .. displayName .. "»?",
                {"Заменить строку", "Отмена"}, 2, function(confirmIndex, confirmColor)
                    if confirmIndex ~= 1 then return end
                    if TALENT_PRIVATE.rowFingerprint(row) ~= before then
                        notifyPlayerOrAll("Содержимое строки изменилось, пока было открыто подтверждение. Выберите строку заново.",
                            confirmColor or color, {1,0.7,0.3})
                        return
                    end
                    local written, reason = IMTalent.writeCatalogRecord(record, row, confirmColor or color)
                    if not written then
                        notifyPlayerOrAll("Не удалось заменить талант: " .. tostring(reason), confirmColor or color,
                            {1,0.4,0.3})
                    end
                end)
        end)
end

function IMTalent.openCatalog(playerColor, source)
    if not source then
        local keys,labels={"BASE"},{"Основная книга"}
        local flags=IM_API_catalogSources()
        if flags.AM then keys[#keys+1]="AM"; labels[#labels+1]="Арсеналы Махария" end
        if flags.INQ then keys[#keys+1]="INQ"; labels[#labels+1]="Руководство по Инквизиции" end
        if #keys==1 then return IMTalent.openCatalog(playerColor,"BASE") end
        return TALENT_PRIVATE.showOptions(playerColor,"Каталог талантов — источник",labels,1,function(i,color)
            if keys[i] then IMTalent.openCatalog(color,keys[i]) end
        end)
    end
    if IM_API_catalogSources()[source]==false then return IMTalent.openCatalog(playerColor) end
    local groups = IMTalent.catalogGroups(source)
    if #groups == 0 then
        notifyPlayerOrAll("Каталог талантов пуст или не прошёл проверку.", playerColor, {1,0.4,0.3})
        return false
    end
    local function showTalents(records, title, color)
        local itemLabels = {}
        for i, record in ipairs(records) do
            itemLabels[i] = TALENT_PRIVATE.talentDisplayName(record.name)
        end
        return TALENT_PRIVATE.showOptions(color, title, itemLabels, 1,
            function(itemIndex, itemColor)
                local record = records[itemIndex]
                if record ~= nil then IMTalent.chooseCatalogRow(record, itemColor) end
            end)
    end
    if source ~= "BASE" then
        local records = {}
        for _, group in ipairs(groups) do
            for _, record in ipairs(group.records) do
                records[#records + 1] = record
            end
        end
        local title = source == "AM" and "Арсеналы Махария" or "Руководство по Инквизиции"
        return showTalents(records, title .. " — таланты", playerColor)
    end
    local labels = {}
    for i, group in ipairs(groups) do
        labels[i] = group.letter .. " — " .. #group.records .. " талантов"
    end
    return TALENT_PRIVATE.showOptions(playerColor, "Каталог талантов — выберите первую букву", labels, 1,
        function(index, color)
            local group = groups[index]
            if group == nil then return end
            showTalents(group.records, "Каталог талантов — " .. group.letter, color)
        end)
end

function IMTalent.clearRow(row)
    row = tonumber(row)
    if row == nil or row < 1 or row > IMTalent.ROWS then return false, "invalid-row" end
    row = math.floor(row)
    if not TALENT_PRIVATE.rowHasData(row) then return false, "empty" end
    local nameId, effectId = "talent_name_" .. row, "talent_effect_" .. row
    if SHEET_INDEX.textbox[nameId] == nil or SHEET_INDEX.textbox[effectId] == nil then
        return false, "missing-input"
    end
    setTextboxValueById(nameId, "")
    setTextboxValueById(effectId, "")
    return true
end

function IMTalent.openClear(playerColor)
    if syncLiveInputValuesToState ~= nil then pcall(syncLiveInputValuesToState) end
    local rows, labels, fingerprints = {}, {}, {}
    for row = 1, IMTalent.ROWS do
        if TALENT_PRIVATE.rowHasData(row) then
            local name, effect = TALENT_PRIVATE.getTalentText(row)
            local description = name ~= "" and name or "без названия"
            local shortEffect = TALENT_PRIVATE.talentShortSummary(effect)
            if shortEffect ~= "" then description = description .. " — " .. shortEffect end
            rows[#rows + 1] = row
            labels[#labels + 1] = "Строка " .. row .. " — " .. description
            fingerprints[#fingerprints + 1] = TALENT_PRIVATE.rowFingerprint(row)
        end
    end
    if #rows == 0 then
        notifyPlayerOrAll("В блоке «Таланты» нет строк с данными для очистки.", playerColor, {0.8,0.9,1})
        return false
    end
    return TALENT_PRIVATE.showOptions(playerColor, "Таланты — какую строку полностью очистить?", labels, 1,
        function(index, color)
            local row = rows[index]
            if row == nil then return end
            if not TALENT_PRIVATE.rowHasData(row)
                or TALENT_PRIVATE.rowFingerprint(row) ~= fingerprints[index] then
                notifyPlayerOrAll("Содержимое строки изменилось, пока был открыт список. Откройте очистку заново.",
                    color, {1,0.7,0.3})
                return
            end
            local cleared, reason = IMTalent.clearRow(row)
            if cleared then
                notifyInfo("Строка " .. row .. " блока «Таланты» полностью очищена.", color, {0.85,0.95,1})
            else
                notifyPlayerOrAll("Не удалось очистить строку талантов: " .. tostring(reason), color, {1,0.4,0.3})
            end
        end)
end

function IMTalent.createButtons()
    if IMMASTER_MODE == true then return false end
    IMTalent.shown = {}

    for row = 1, IMTalent.ROWS do
        local talentRow = row -- отдельная переменная для замыкания callback в Lua/TTS
        local nameField = SHEET_INDEX.textbox["talent_name_" .. tostring(row)]
        local basePos = nameField ~= nil and nameField.pos or nil
        if basePos ~= nil then
            local funcName = "talentInfo_" .. tostring(talentRow)
            self.setVar(funcName, function(_, playerColor, altClick)
                IMTalent.click(talentRow, playerColor, altClick == true)
            end)

            local params, signature = IMTalent.buttonParams(row)
            params.click_function = funcName
            params.function_owner = self
            params.position = {
                basePos[1] + IMTalent.OFFSET[1],
                basePos[2] + IMTalent.OFFSET[2],
                basePos[3] + IMTalent.OFFSET[3],
            }
            params.width = IMTalent.SIZE.width
            params.height = IMTalent.SIZE.height
            params.font_size = IMTalent.SIZE.font_size
            params.font_color = params.font_color or buttonFontColor

            createRegisteredButton("talent_info:" .. tostring(talentRow), params)
            IMTalent.shown[talentRow] = signature
        end
    end

    local lockPos = LOCK_GROUP_BY_KEY.talents.pos
    self.setVar("talentCatalogPick", function(_, playerColor, altClick)
        if altClick == true then IMTalent.openClear(playerColor)
        else IMTalent.openCatalog(playerColor) end
    end)
    createRegisteredButton("talent_catalog:add", {
        click_function = "talentCatalogPick",
        function_owner = self,
        label = "+",
        position = {lockPos[1] - 0.051, lockPos[2] + 0.001, lockPos[3]},
        scale = buttonScale,
        width = 250,
        height = 250,
        font_size = 240,
        color = buttonColor,
        font_color = buttonFontColor,
        tooltip = "ЛКМ — добавить талант из каталога; ПКМ — полностью очистить выбранную строку.",
    })
    return true
end

function IMTalent.formatAppliedEffects(effects)
    if type(effects) ~= "table" or #effects == 0 then return nil end
    local parts = {}
    local count = #effects
    local limit = math.min(count, 5)
    for i = 1, limit do
        local effect = effects[i]
        if type(effect) == "table" and TALENT_SUPPORTED_EFFECTS[effect.kind]
            and type(effect.value) == "number" and effect.value == math.floor(effect.value)
            and effect.value ~= 0 and TALENT_PRIVATE.talentFiniteNumber(effect.value) then
            local name = TALENT_PRIVATE.talentNonEmptyString(effect.talentName) and effect.talentName
                or tostring(effect.talentId or "Талант")
            local sign = effect.value > 0 and "+" or ""
            parts[#parts + 1] = name .. " (" .. sign .. tostring(effect.value) .. (effect.kind == "advantage" and " Преимущество)" or " КУ)")
        end
    end
    if #parts == 0 then return nil end
    if count > limit then parts[#parts + 1] = "ещё " .. tostring(count - limit) end
    return "Таланты: " .. table.concat(parts, ", ")
end

end -- scope IMTalent internals

function createTextbox()
    IM_S1_Fields.mount()
    for i, data in ipairs(SHEET_LAYOUT.textbox) do
        if not UI.inputs["textbox:" .. data.id] then
            local funcName = "textbox"..i
            local func = function(_, playerColor, val, sel) click_textbox(i,val,sel,playerColor) end
            self.setVar(funcName, func)

            local lockGroup = getTextboxLockGroup(data.id)
            local inputLocked = lockGroup ~= nil
                and sheetState.locks ~= nil
                and sheetState.locks[lockGroup] == true

            createRegisteredInput("textbox:" .. data.id, {
                input_function = funcName,
                function_owner = self,
                label          = data.label,
                alignment      = data.alignment,
                position       = data.pos,
                rotation       = inputLocked and LOCK_FLIP_ROTATION or UNLOCK_ROTATION,
                scale          = inputLocked and getLockedInputScale() or buttonScale,
                width          = data.width,
                height         = (data.font_size*data.rows)+24,
                font_size      = data.font_size,
                color          = getCharacteristicFieldColor(data.id) or buttonColor,
                font_color     = buttonFontColor,
                value          = sheetState.values[data.id],
                tooltip        = getTextboxTooltip(data),
            })
        end
    end
end

--=====================================================================
-- ОПЫТ (кнопочные счётчики «Свободно» и «Потрачено»)
--=====================================================================
-- Оба счётчика независимы от групп блокировок.
-- «Свободно»: ЛКМ — добавить ОО; ПКМ — удалить ОО без увеличения «Потрачено».
-- «Потрачено»: ЛКМ — перенести ОО из свободного запаса; ПКМ — очистить счётчик.

local function getXpCurrent()
    return math.max(0, math.floor(tonumber(sheetState.counters.xp_current) or 0))
end

local function getXpSpent()
    return math.max(0, math.floor(tonumber(sheetState.counters.xp_spent) or 0))
end

local function getXpCurrentTooltip(value)
    return "Свободный опыт: " .. tostring(value)
        .. ". ЛКМ — добавить опыт; ПКМ — удалить свободный опыт без переноса в «Потрачено»."
end

local function getXpSpentTooltip(value)
    return "Потрачено опыта: " .. tostring(value)
        .. ". ЛКМ — потратить опыт из «Свободно»; ПКМ — очистить счётчик «Потрачено»."
end

updateXpCurrentButton = function()
    local value = getXpCurrent()
    editButtonByKey("xp_current", {
        label = tostring(value),
        color = buttonColor,
        font_color = buttonFontColor,
        tooltip = getXpCurrentTooltip(value),
    })
end

local function updateXpSpentButton()
    local value = getXpSpent()
    editButtonByKey("xp_spent", {
        label = tostring(value),
        color = buttonColor,
        font_color = buttonFontColor,
        tooltip = getXpSpentTooltip(value),
    })
end

local function parsePositiveXpAmount(textValue, playerColor)
    local entered = tostring(textValue or ""):match("^%s*(.-)%s*$") or ""
    local amount = entered:match("^%d+$") and tonumber(entered) or nil
    if amount == nil or amount <= 0 then
        sendThemedToColor("Введите целое число очков опыта больше нуля.", playerColor, {1,0.4,0.3})
        return nil
    end
    return amount
end

local function addFreeExperience(amount, playerColor)
    local before = getXpCurrent()
    local after = before + amount
    sheetState.counters.xp_current = after
    updateXpCurrentButton()
    updateSave()
    printInfoToAll(
        formatRollHeader(playerColor) .. " добавляет свободный опыт: [FFDD55][b]+" .. tostring(amount) ..
        "[/b][-]. Свободно: [FFDD55][b]" .. tostring(after) .. "[/b][-].",
        getMessageColor()
    )
    return true
end

local function removeFreeExperience(amount, playerColor)
    local before = getXpCurrent()
    if amount > before then
        notifyPlayerOrAll(
            string.format("Недостаточно свободного опыта: доступно [b]%d[/b], запрошено удалить [b]%d[/b]. Ничего не изменено.", before, amount),
            playerColor, {1,0.4,0.3}
        )
        return false
    end

    local after = before - amount
    sheetState.counters.xp_current = after
    updateXpCurrentButton()
    updateSave()
    printInfoToAll(
        formatRollHeader(playerColor) .. " удаляет свободный опыт без траты: [FFDD55][b]-" .. tostring(amount) ..
        "[/b][-]. Осталось свободно: [FFDD55][b]" .. tostring(after) .. "[/b][-]. Счётчик «Потрачено» не изменён.",
        getMessageColor()
    )
    return true
end

local function showFreeXpDialog(playerColor, adding)
    local player = getPlayerObject(playerColor)
    if player == nil then return end

    local current = getXpCurrent()
    local title = adding
        and ("Сколько очков опыта добавить? Сейчас свободно: " .. tostring(current) .. ".")
        or ("Сколько свободного опыта удалить без траты? Сейчас свободно: " .. tostring(current) .. ". «Потрачено» не изменится.")
    player.showInputDialog(title, "", function(textValue, callbackColor)
        local recipient = callbackColor or playerColor
        local amount = parsePositiveXpAmount(textValue, recipient)
        if amount == nil then return end
        if adding then addFreeExperience(amount, recipient)
        else removeFreeExperience(amount, recipient) end
    end)
end

function click_xp_current(playerColor, altClick)
    showFreeXpDialog(playerColor, not (altClick == true))
end

-- Трата опыта: уменьшает «Свободно» и увеличивает «Потрачено» на ту же сумму.
local function spendExperience(amount, playerColor)
    local available = getXpCurrent()
    if amount > available then
        notifyPlayerOrAll(
            string.format("Недостаточно свободного опыта: доступно [b]%d[/b], требуется [b]%d[/b]. Ничего не потрачено.", available, amount),
            playerColor, {1,0.4,0.3}
        )
        return false
    end

    local spentTotal = getXpSpent() + amount
    local remaining = available - amount
    sheetState.counters.xp_current = remaining
    sheetState.counters.xp_spent = spentTotal
    updateXpCurrentButton()
    updateXpSpentButton()
    updateSave()

    printInfoToAll(
        formatRollHeader(playerColor) .. " тратит опыт: [FFDD55][b]" .. tostring(amount) ..
        "[/b][-]. Осталось свободно: [FFDD55][b]" .. tostring(remaining) .. "[/b][-], потрачено всего: [FFDD55][b]" .. tostring(spentTotal) .. "[/b][-].",
        getMessageColor()
    )
    return true
end

local function showXpSpendDialog(playerColor)
    local player = getPlayerObject(playerColor)
    if player == nil then return end

    local available = getXpCurrent()
    player.showInputDialog(
        "Сколько очков опыта потратить? Сумма вычтется из «Свободно» (сейчас: " .. tostring(available) ..
        ") и прибавится к «Потрачено» (сейчас: " .. tostring(getXpSpent()) .. ").",
        "",
        function(textValue, callbackColor)
            local recipient = callbackColor or playerColor
            local amount = parsePositiveXpAmount(textValue, recipient)
            if amount ~= nil then spendExperience(amount, recipient) end
        end
    )
end

local function showXpSpentResetDialog(playerColor)
    local player = getPlayerObject(playerColor)
    if player == nil then return end

    local spent = getXpSpent()
    player.showConfirmDialog(
        "Очистить потраченный опыт? Счётчик «Потрачено» (сейчас " .. tostring(spent) ..
        ") будет сброшен в 0. «Свободно» не изменится.",
        function(confirmedColor)
            local before = getXpSpent()
            if before <= 0 then return end
            sheetState.counters.xp_spent = 0
            updateXpSpentButton()
            updateSave()
            printInfoToAll(
                formatRollHeader(confirmedColor) .. " очищает счётчик потраченного опыта (было [b]" .. tostring(before) .. "[/b]).",
                getMessageColor()
            )
        end
    )
end

function click_xp_spent(playerColor, altClick)
    if altClick == true then showXpSpentResetDialog(playerColor)
    else showXpSpendDialog(playerColor) end
end

function createXpCurrentControl()
    local data = SHEET_LAYOUT.xpCurrent
    self.setVar("xpCurrentClick", function(_, playerColor, altClick)
        click_xp_current(playerColor, altClick)
    end)

    local value = getXpCurrent()
    createRegisteredButton("xp_current", {
        click_function = "xpCurrentClick",
        function_owner = self,
        label = tostring(value),
        position = data.pos,
        scale = buttonScale,
        width = data.width,
        height = data.height,
        font_size = data.font_size,
        color = buttonColor,
        font_color = buttonFontColor,
        tooltip = getXpCurrentTooltip(value),
    })
end

function createXpSpentControl()
    local data = SHEET_LAYOUT.xpSpent
    self.setVar("xpSpentClick", function(_, playerColor, altClick)
        click_xp_spent(playerColor, altClick)
    end)

    local value = getXpSpent()
    createRegisteredButton("xp_spent", {
        click_function = "xpSpentClick",
        function_owner = self,
        label = tostring(value),
        position = data.pos,
        scale = buttonScale,
        width = data.width,
        height = data.height,
        font_size = data.font_size,
        color = buttonColor,
        font_color = buttonFontColor,
        tooltip = getXpSpentTooltip(value),
    })
end

--=====================================================================
-- КНОПОЧНЫЕ СЧЁТЧИКИ (Соляры, три пользовательские валюты, Порча)
--=====================================================================

local RESOURCE_COUNTER_BY_ID = {}
for _, data in ipairs(SHEET_LAYOUT.resource_counters) do
    assert(RESOURCE_COUNTER_BY_ID[data.id] == nil, "повторный id ресурсного счётчика: " .. tostring(data.id))
    RESOURCE_COUNTER_BY_ID[data.id] = data
end

local function isResourceCounterLocked(data)
    return data ~= nil
        and data.lock_group ~= nil
        and sheetState.locks ~= nil
        and sheetState.locks[data.lock_group] == true
end

local function getResourceCounterName(data)
    if data ~= nil and data.name_field ~= nil then
        local name = tostring(sheetState.values[data.name_field] or "")
        name = name:match("^%s*(.-)%s*$") or ""
        if name ~= "" then return name end
    end
    return data ~= nil and (data.label or data.id) or "валюта"
end

local function updateResourceCounterButton(data)
    if data == nil then return end
    local value = tonumber(sheetState.counters[data.id]) or 0
    local label = (data.display_prefix or "") .. tostring(value)
    local locked = isResourceCounterLocked(data)
    editButtonByKey("resource_counter_value:" .. data.id, {
        label = label,
        color = locked and {0.62,0.62,0.62} or buttonColor,
        font_color = buttonFontColor,
        tooltip = locked
            and (getResourceCounterName(data) .. ": ЛКМ — показать значение в общем чате; ПКМ — изменение запрещено блокировкой.")
            or ("ЛКМ — показать значение в общем чате; ПКМ — задать точное значение для «" .. getResourceCounterName(data) .. "»."),
    })
    for i, step in ipairs(data.steps or {}) do
        editButtonByKey("resource_counter_step:" .. data.id .. ":" .. i, {
            color = locked and {0.62,0.62,0.62} or buttonColor,
            font_color = buttonFontColor,
            tooltip = locked and "Счётчик заблокирован." or ("Изменить «" .. getResourceCounterName(data) .. "» на " .. formatSigned(step.delta) .. "."),
        })
    end
end

-- Перекрашивает кнопки группы после смены блокировки (вызывается из toggleInputLockGroup).
refreshResourceCounterLockVisuals = function(groupKey)
    for _, data in ipairs(SHEET_LAYOUT.resource_counters) do
        if data.lock_group == groupKey then updateResourceCounterButton(data) end
    end
end

local function setResourceCounterValue(id, newValue, playerColor, force)
    local data = RESOURCE_COUNTER_BY_ID[id]
    if data == nil then return false end
    -- force=true используется только доверенным внутренним путём API (с проверкой GUID листа 2),
    -- чтобы игровые события не блокировались пользовательским замком счётчика.
    if force ~= true and isResourceCounterLocked(data) then
        notifyPlayerOrAll("Счётчик «" .. getResourceCounterName(data) .. "» заблокирован.", playerColor, {1,0.65,0.3})
        return false
    end

    local value = tonumber(newValue)
    if value == nil or value ~= math.floor(value) then
        notifyPlayerOrAll("Значение валюты должно быть целым неотрицательным числом.", playerColor, {1,0.4,0.3})
        return false
    end
    value = math.max(0, value)

    local oldValue = tonumber(sheetState.counters[id]) or 0
    if oldValue == value then return false end
    if id=="corruption" and value>oldValue then sheetState.corruptionDecisionResolved=false end
    sheetState.counters[id] = value
    updateResourceCounterButton(data)
    updateSave()
    -- Порог риска зависит от характеристик, но предупреждение — от самой Порчи.
    if id == "corruption" then checkCorruptionThreshold() end
    return true
end

-- Порча, Книга правил, стр. 221–224. Таблицы идут полосами по пять результатов.
IMCorruption = {}
do
    local C, byName = IMCorruption, {}
    local tables = {
        {
            {"Ведьмина метка","На вашей плоти появляется клеймо в виде символа кого-то из Губителей или восьмиконечной звезды. Бросьте кости по таблице со стр. 211, чтобы понять, где появилась метка."},
            {"Иссохшее тело","Ваша бледность становится по-настоящему трупной, а мышцы высыхают. Вы навсегда теряете 10 единиц Выносливости, а улучшения Атлетики и Стойкости теперь стоят вам вдвое дороже."},
            {"Хлёсткие щупальца","Из вашего тела вырастает щупальце. Бросьте кости по таблице со стр. 211, чтобы понять, где оно. Если щупальце вырастает на конечности, оно заменяет её. Безоружные атаки щупальцем получают свойства Длинное и Состояние (Обездвиживание)."},
            {"Нечеловеческая красота","Ваша кожа становится жутко безупречной – люди не могут оторвать от неё глаз. Вы получаете +10 к Товариществу, когда люди могут видеть ваше лицо. На вашей коже никогда не появится изъянов или шрамов."},
            {"Железная кожа","У вас на теле разрастается металлическая чешуя или появляются рудные жилы. Вы получаете +2 к броне на всех зонах попадания, но навсегда теряете 10 единиц Ловкости."},
            {"Новый рот","Где-то на вашем теле вырастает ещё один рот. Бросьте кости по таблице со стр. 211, чтобы понять, где он. Рот будто бы живёт своей жизнью – он может шептать, а иногда и кричать на неведомых вам языках."},
            {"Едкая кровь","Вместо крови в ваших сосудах течёт кислота или кипящая смола, которая каким-то образом не вреди вашей собственной плоти. Если вы получаете раны или состояние Кровотечение, все существа в непосредственной близости получают столько же урона, сколько ран вы получили."},
            {"Живая тень","Ваша тень вырастает, становится густой, независимо от освещения и перестаёт повторять ваши движения. Находясь в темноте, где вашу тень не видно, вы чувствуете себя неуютно, ведь знаете, что сейчас она делает что-то ужасное."},
            {"Раздутый зверь","Ваше тело раздувает, мышцы разрастаются, и вы становитесь ужасно тучным или пугающе мускулистым (или то и другое). Вы получаете преимущество во встречных проверках Атлетики."},
            {"Лишний глаз","Где-то на вашем теле вырастает новый глаз. Бросьте кости по таблице со стр. 211, чтобы понять, где он. Этот глаз видит незримое вам. Когда вы смотрите этим глазом, считается, что у вас есть фотовизор (см. стр. 144)."},
            {"Изогнутые рога","Из вашей головы появляются костяные наросты. Ими можно совершать безоружные атаки – они не будут иметь свойства Бесполезное."},
            {"Демонический облик","Ваша внешность изменяется, отчего вы начинаете напоминать зверя или чудовище. Вы получаете -2 успеха в проверках Товарищества, когда люди могут видеть ваше лицо. Исключение – проверки Взаимопонимания (Запугивание) – они получают +2 успеха."},
            {"Пальцеходящие ноги","Ваши ноги обрастают мускулами, что делает вас намного ловчее. Вы получаете преимущество в проверках Атлетики, предпринятых, чтобы бегать, прыгать или иным образом использовать свои ноги."},
            {"Перья","На вашем теле хаотично вырастают перья. Дважды бросьте кости по таблице со стр. 211, чтобы понять, где они появились. Перья могут быть любого цвета (даже многих сразу)."},
            {"Варповы когти","Ваши пальцы удлиняются и превращаются в жуткие тёмные когти. Ваши безоружные атаки теряют свойство Бесполезное и получают свойство Разрывающее (1)."},
            {"Световая непоследовательность","Вы не появляетесь в зеркалах и других отражающих поверхностях, а также на видзаписях, что фиксируют происходящее в видимом световом спектре."},
            {"Гноящаяся рана","Одна из ваших старых ран открывается и не поддаётся никакому лечению. Одна критическая рана, что вы получили в прошлом, возвращается и не может быть исцелена. Вы всегда считаетесь имеющим одну неисцелённую критическую рану."},
            {"Распухший язык","Ваш язык раздувается и начинает хаотично дергаться. Вы получаете штраф -10 на все проверки, требующие говорения."},
            {"Металлическая плоть","Ваша броня и аугметика срастаются с плотью и обретают способность отрастать, будучи отрублен-ными или повреждёнными. Вживлённые вам предметы вы можете чинить, предпринимая проверки Стойкости. Проверки, предпринятые, чтобы починить что-либо с помощью умения Техника или иными «нормальными» способами, для вас получают помеху. Вы не можете изменить состав своего доспеха или дополнить его чем-либо."},
            {"Исцеление Варпом","Порча кипит в вашей плоти и затягивает ваши раны, хотите вы того или нет. Вы теряете все очки судьбы и не можете их восстанавливать, но всегда исцеляете одну рану в начале своего хода. Кроме того, потерянные вами конечности отрастут через день."},
        },
        {
            {"Чёрное сердце","Вы становитесь более чёрствым, жестоким и мстительным. Всякий раз, получая порчу, вы получаете +1 её очко."},
            {"Ненормальный аппетит","Неконтролируемое желание пожирать нечто недопустимое в обществе. Если вы не будете потакать этой страсти целую неделю, то получите состояние Усталость, снять которое можно лишь утолив ваш ненормальный голод."},
            {"Мания","Вы становитесь одержимы тем, что вызвало у вас это осквернение, и должны заставлять себя сосредоточиться на чём-то ином, когда остаётесь в одиночестве. Между заданиями вы должны предпринимать трудную (-10) проверку Дисциплины, для того, чтобы предаться какому-либо занятию (см. главу 8)."},
            {"Сглаз","Удача смеётся над вами в самые опасные мгновения. Тратя очко судьбы, бросайте к10. На 7-10 очко тратится, но не действует."},
            {"Подозрительная дурнота","Вы плохо себя чувствуете, если видите, слышите или обоняете что-то совершенно невинное – молитвенники, священные предметы, херувимов, человеческий смех, свежую еду. Сталкиваясь с предметом, что вам невыносим, вы получаете Оглушение до конца вашего следующего хода."},
            {"Неизбывная паранойя","Вы постоянно тревожитесь и каждый миг ждёте предательства даже от близких друзей. Вы больше не можете применять действие Помощь (см. стр. 208) или получать от него преимущества."},
            {"Тёмный шёпот","Неразборчивые чужацкие и сверхъестественные голоса постоянно звучат у вас в ушах. Вы получаете помеху в проверках Бдительности (Слух)."},
            {"Фантомные воспоминания","Вы вспоминаете о событиях, которые никогда не случались – по крайней мере, все так говорят. Вы не можете отличить свои настоящие воспоминания от ложных."},
            {"Необъяснимый страх","Самые невинные или даже приятные вещи вызывают у вас ужас и отталкивают. Обсудите с ведущим, чего вы теперь боитесь. Сталкиваясь с предметом своей фобии, вы должны пройти среднюю (+0) проверку Дисциплины (Страх) или получить состояние Страх."},
            {"Обмороки","Иногда вы необъяснимо лишаетесь чувств. При каждом фиаско, вы должны пройти среднюю (+0) проверку Стойкости (Неустанность) или стать беспомощным на 1к10 раундов."},
            {"Очарование смерти","Вас завораживает вид крови и ран. Если персонаж в вашей зоне (в том числе вы сами) получает критическую рану, вы должны пройти среднюю (+0) проверку Дисциплины или будете оглушены до конца вашего следующего хода."},
            {"Колёса внутри колёс","Вы болезненно чётко подмечаете мельчайшие тики и легко читаете язык дела. Вы получаете преимущество во всех проверках Чутья (Люди)."},
            {"Бесконечный зуд","Вам постоянно кажется, что под вашей кожей ползает нечто мерзкое."},
            {"Чутьё Варпа","Закрыв глаза, вы видите слабый отблеск Имматериума, кипящий под тонкой плёнкой сущего. Вы получаете одно улучшение Бдительности (Психическое чутьё), даже если не имеете таланта Псайкер."},
            {"Глаза","Вам кажется, что в каждой тени таится множество глаз, что следят за вами. Вы должны проходить трудную (-10) проверку Дисциплины (Страх), чтобы войти в полутемное или тёмное место, иначе вас будет мучить Страх."},
            {"Взгляд в пустоту","Невыразимые ужасы пустоты отражаются в ваших глазах. Существо, что напрямую встречается с вами взором, должно пройти среднюю (+0) проверку Дисциплины (Страх) или испытает Страх перед вами."},
            {"Вкус пепла","Всё, что вы едите, на вкус неотличимо от пепла, крови и костей."},
            {"Тёмные видения","Вы испытываете видения будущих страданий. Раз в день, когда вы получили бы критическую рану в итоге атаки, вы можете заявить, что предвидели это. Вы автоматически избегаете этой атаки и не получаете урона, но приобретаете одно очко порчи, ибо приближаетесь к незавидной участи."},
            {"Покровитель из Варпа","Вы привлекли внимание демонической сущности, что стремится изменить вашу судьбу в своих интересах. Вы получаете дополнительное очко судьбы, но всякий раз, когда вы тратите или сжигаете очки судьбы, считается, что вы столкнулись с малым источником порчи."},
            {"Психическое пробуждение","Ваша связь с Варпом неконтролируемо усиливается. Вы получаете талант Псайкер (см. стр. 114) и одну случайную малую психосилу (см. стр. 160). Каждый прорыв Варпа приносит вам +1 очко порчи."},
        },
    }
    local kinds = {"Мутация","Осквернение"}
    for kind,items in ipairs(tables) do
        for index,item in ipairs(items) do
            item.kind,item.index,item.name=kind,index,item[1]
            item.tip=item.name.."  ·  "..kinds[kind].."\n"..item[2]..
                string.format("\nк100  %02d–%02d  ·  стр. %d",index*5-4,index*5%100,221+kind)
            byName[IMTalent.normalizeName(item.name)]=item
        end
    end
    function C.lookup(die,d100)
        return tables[die%2+1][math.ceil(d100/5)]
    end
    function C.find(name)
        -- MoonSharp treats к as : in a character class. Use literal separators.
        local text=tostring(name or "")
        local exact=byName[IMTalent.normalizeName(text)]
        if exact then return exact end
        local cut=math.min(text:find(":",1,true) or math.huge,text:find("(",1,true) or math.huge,
            text:find("\n",1,true) or math.huge)
        if cut<math.huge then return byName[IMTalent.normalizeName(text:sub(1,cut-1))] end
    end
    local function key(i) return i==1 and "mutations" or "mutations_"..i end
    function C.isField(id)
        return id == "mutations" or type(id) == "string" and id:match("^mutations_[2-8]$") ~= nil
    end
    local function inventory(excludedRow)
        local seen,counts,empty={},{0,0}
        local function count(value)
            local item=C.find(value)
            if item and not seen[item] then
                seen[item]=true
                counts[item.kind]=counts[item.kind]+1
            end
        end
        for i=1,8 do
            local value=sheetState.values[key(i)] or ""
            if not empty and not value:find("%S") then empty=i end
            if i ~= excludedRow then count(value) end
        end
        for _,name in ipairs(sheetState.corruptionExtra) do count(name) end
        return seen,counts,empty
    end
    C.displayColors = {}
    function C.computeDisplays(changed)
        if IMMASTER_MODE then return end
        local _, counts = inventory()
        local function display(id, title, count, limit)
            if count == 0 then
                C.displayColors[id] = nil
                putDerivedValue(id, "", changed)
                return
            end
            local color = buttonFontColor
            if limit ~= nil then
                if count >= limit then
                    color = {0.66, 0.08, 0.08}
                else
                    -- Половина лимита соответствует янтарному цвету, предел — красному.
                    local ratio = count / limit
                    local step = ratio <= 0.5 and ratio * 2 or (ratio - 0.5) * 2
                    local from = ratio <= 0.5 and {0.09, 0.35, 0.13} or {0.52, 0.27, 0.04}
                    local to = ratio <= 0.5 and {0.52, 0.27, 0.04} or {0.66, 0.08, 0.08}
                    color = {}
                    for i = 1, 3 do color[i] = from[i] + (to[i] - from[i]) * step end
                end
            end
            C.displayColors[id] = color
            putDerivedValue(id, title .. " " .. count .. "/" .. (limit or "—"), changed)
        end
        display("corruption_mutations", "Мутации", counts[1], getCharacteristicBonus("tgh"))
        display("corruption_defilements", "Осквернения", counts[2], getCharacteristicBonus("wil"))
    end
    function C.amount(base,breach)
        local seen=inventory()
        if breach and seen[tables[2][20]] then base=base+1 end
        if base>0 and seen[tables[2][1]] then base=base+1 end
        return base
    end
    function C.gain(base,color)
        local delta=C.amount(base)
        if delta>0 then setResourceCounterValue("corruption",sheetState.counters.corruption+delta,color,true) end
        printInfoToAll(formatPublicCharacterHeader(color).." · Порча +"..delta.." · всего "..sheetState.counters.corruption,getMessageColor())
    end
    local busy
    local function warn(color,msg)
        notifyPlayerOrAll(msg,color,{1,0.72,0.35})
    end
    local function ready(color)
        if IMMASTER_MODE then return false end
        if busy==sheetState then warn(color,"Дождитесь результата броска Порчи.") return false end
        return true
    end
    local function refresh()
        updateSave()
        createDiceSpawnContextMenu()
    end
    function C.roll(row,color,kind)
        if not ready(color) then return end
        IM_S1_Fields.flush()
        local _,counts,free=inventory()
        if row and (sheetState.values[key(row)] or ""):find("%S") then
            return warn(color,"Строка занята. Выберите пустую или используйте ПКМ → Порча для автоматического размещения.")
        end
        row=row or free
        local state=sheetState
        local debt=state.corruptionTransform
        if kind and debt then return warn(color,"Сначала завершите преображение по к10.") end
        local die=debt and debt.die
        local retries=0
        busy=state
        local function stop(msg)
            busy=nil
            warn(color,msg.." Повторите через ПКМ → Порча.")
        end
        local function nextDie()
            local sides=(kind or die) and 100 or 10
            local once=false
            local purpose="выбор таблицы изменения"
            if sides==100 then
                purpose=(retries>0 and "повторный бросок · " or "")..kinds[kind or (die%2==0 and 1 or 2)]
            end
            printInfoToAll(formatPublicCharacterHeader(color).." · Порча · "..purpose.." · 1к"..sides,getMessageColor())
            rollPhysicalDiceGroups({{name="change",diceType=sides,diceCount=1}},function(result)
                if once or sheetState~=state or busy~=state then return end
                once=true
                local value=result.change and result.change.values[1]
                if result.error or not value or value<1 or value>sides then return stop("Не удалось бросить к"..sides..".") end
                if not kind and not die then
                    die=value
                    if debt then debt.die=die updateSave() end
                    if counts[die%2+1]>=20 then return stop("Таблица исчерпана.") end
                    return nextDie()
                end
                IM_S1_Fields.flush()
                local seen,totals,slot=inventory()
                local item=kind and tables[kind][math.ceil(value/5)] or C.lookup(die,value)
                if seen[item] then
                    retries=retries+1
                    if retries>=20 or totals[item.kind]>=20 then return stop("Не удалось выбрать новый результат.") end
                    return nextDie()
                end
                busy=nil
                state.corruptionTransform=nil
                if row and not (state.values[key(row)] or ""):find("%S") then slot=row end
                if slot then
                    setTextboxValueById(key(slot),item.name)
                else
                    table.insert(state.corruptionExtra,item.name)
                    updateAllCalculations("mutations")
                end
                refresh()
                printInfoToAll(formatPublicCharacterHeader(color)..(die and " · к10 "..die.." → " or " · ")..kinds[item.kind]..
                    " · к100 "..value.." · "..item.name..(retries>0 and " · перебросов "..retries or "")..
                    (slot and " · строка "..slot or " · сохранено в ПКМ → Порча"),getMessageColor())
                totals[item.kind]=totals[item.kind]+1
                if totals[1]>(getCharacteristicBonus("tgh") or math.huge) or totals[2]>(getCharacteristicBonus("wil") or math.huge) then
                    printInfoToAll("Гибель тела и разума · "..formatPublicCharacterHeader(color)..
                        " превращается в отродье Хаоса и переходит под управление ведущего (стр. 224).",{1,0.4,0.3})
                end
            end)
        end
        nextDie()
    end

    function C.test(color,source,choice)
        if not ready(color) then return end
        if not source and (not sheetState.corruptionDecisionPending or sheetState.corruptionTransform) then return end
        local state=sheetState
        local start=state.counters.corruption
        local threshold=getCorruptionThreshold()
        local skill=choice==1 and "fortitude" or "discipline"
        local label=(source and "Источник Порчи ("..source..")" or "Порог Порчи (+0)")..
            " · "..(choice==1 and "Стойкость" or "Дисциплина")
        busy=state
        local completed=false
        performPercentileTest(label,"tot_"..skill,color,{category="resistance",skill=skill,corruptionResistance=true,onComplete=function(reply)
            if completed or state~=sheetState then return end
            completed=true
            busy=nil
            local r=reply.result
            if not r or type(r.success)~="boolean" then return end
            if source then return C.gain(math.max(0,source-(r.success and math.max(0,r.sl) or 0)),color) end
            if not state.corruptionDecisionPending or start~=state.counters.corruption or threshold~=getCorruptionThreshold() then
                return warn(color,"Порча или порог изменились. Проверьте задачу заново.")
            end
            state.corruptionDecisionPending=false
            state.corruptionDecisionResolved=true
            if r.success then
                warn(color,"Скверна под контролем до следующего получения Порчи.")
            else
                local loss=getCharacteristicBonus("wil")
                state.corruptionTransform={}
                setResourceCounterValue("corruption",start-loss,color,true)
                warn(color,"Порча −"..loss.." · осталось "..state.counters.corruption..". Требуется преображение.")
            end
            refresh()
            if not r.success then C.roll(nil,color) end
        end})
    end
    local function choose(color,title,options,callback)
        local p=getPlayerObject(color)
        if not p then return end
        local state,used=sheetState,false
        p.showOptionsDialog(title,options,1,function(_,i)
            if used or state~=sheetState or not options[i] then return end
            used=true
            if ready(color) then callback(i) end
        end)
    end
    function C.menu(color)
        if not ready(color) then return end
        local _,counts=inventory()
        local labels,actions={},{}
        local function add(label,action)
            labels[#labels+1]=label
            actions[#actions+1]=action
        end
        local function resistance(source)
            local choices={"Стойкость","Дисциплина"}
            if source then table.insert(choices,"Получить без проверки") end
            choose(color,source and "Источник Порчи · "..source.." очк. Успех уменьшает Порчу на КУ."
                or "По решению ведущего в следующем приключении · средняя (+0)",choices,function(i)
                if i==3 then C.gain(source,color) else C.test(color,source,i) end
            end)
        end
        if sheetState.corruptionTransform then
            add("Завершить преображение",function() C.roll(nil,color) end)
        elseif sheetState.corruptionDecisionPending then
            add("Проверка порога (+0)",function() resistance(nil) end)
            add("Внести решение ведущего вручную",function() showCorruptionDecisionDialog(color) end)
        end
        for i,n in ipairs({1,2,4}) do
            add(({"Малый","Средний","Серьёзный"})[i].." источник (+"..n..")",function() resistance(n) end)
        end
        if not sheetState.corruptionTransform then
            add("к10 → к100 · без изменения Порчи",function() C.roll(nil,color) end)
        end
        for _,name in ipairs(sheetState.corruptionExtra) do
            add("Доп. · "..name,function() notifyPlayerOrAll(C.find(name).tip,color,getMessageColor()) end)
        end
        choose(color,"Порча "..sheetState.counters.corruption.." / "..(getCorruptionThreshold() or "—")..
            " · Мутации "..counts[1].." / "..(getCharacteristicBonus("tgh") or "—")..
            " · Осквернения "..counts[2].." / "..(getCharacteristicBonus("wil") or "—"),labels,function(i) actions[i]() end)
    end
    local function selectEntry(row, color, kind)
        IM_S1_Fields.flush()
        local id = key(row)
        local original = sheetState.values[id] or ""
        local seen = inventory(row)
        local labels, entries = {}, {}
        for _, item in ipairs(tables[kind]) do
            if not seen[item] then
                labels[#labels + 1], entries[#entries + 1] = item.name, item
            end
        end
        if #entries == 0 then return warn(color, "В этой таблице не осталось свободных записей.") end
        choose(color, "Строка " .. row .. " · " .. kinds[kind], labels, function(i)
            local item = entries[i]
            local function apply()
                IM_S1_Fields.flush()
                if (sheetState.values[id] or "") ~= original then
                    return warn(color, "Строка изменилась. Откройте список заново.")
                end
                local recorded = inventory(row)
                if recorded[item] then return warn(color, "Эта запись уже есть на листе.") end
                if setTextboxValueById(id, item.name) then refresh() end
            end
            if original:find("%S") and original ~= item.name then
                choose(color, "Заменить запись в строке " .. row .. "?", {"Отмена", "Записать «" .. item.name .. "»"},
                    function(choice) if choice == 2 then apply() end end)
            else
                apply()
            end
        end)
    end
    function C.buttons()
        if IMMASTER_MODE then return end
        for i=1,8 do
            local fn="corruptionRoll_"..i
            self.setVar(fn,function(_,color,alt)
                if not ready(color) then return end
                if alt then
                    choose(color, "Строка " .. i .. " · Выбрать из таблицы", {"Мутации", "Осквернения"},
                        function(kind) selectEntry(i, color, kind) end)
                else
                    choose(color, "Строка " .. i .. " · Порча", {"Бросить кубик", "Бросок Мутаций", "Бросок Осквернения"},
                        function(choice) C.roll(i, color, choice > 1 and choice - 1 or nil) end)
                end
            end)
            createRegisteredButton(fn,{click_function=fn,function_owner=self,label="к10",scale=buttonScale,
                position={1.444,0.052,SHEET_INDEX.textbox[key(i)].pos[3]},width=260,height=198,font_size=146,
                color=buttonColor,font_color=buttonFontColor,
                tooltip="ЛКМ — к10 → к100 или к100 по выбранной таблице. ПКМ — выбрать запись из списка."})
        end
    end
end

local function showResourceCounterInputDialog(id, playerColor)
    local data = RESOURCE_COUNTER_BY_ID[id]
    if data == nil then return end
    if isResourceCounterLocked(data) then
        notifyPlayerOrAll("Счётчик «" .. getResourceCounterName(data) .. "» заблокирован.", playerColor, {1,0.65,0.3})
        return
    end
    local player = getPlayerObject(playerColor)
    if player == nil then return end
    local current = tonumber(sheetState.counters[id]) or 0
    local name = getResourceCounterName(data)
    player.showInputDialog(
        "Введите точное целое неотрицательное значение для «" .. name .. "».",
        tostring(current),
        function(textValue, callbackColor)
            local entered = tostring(textValue or ""):match("^%s*(.-)%s*$") or ""
            local amount = entered:match("^%d+$") and tonumber(entered) or nil
            if amount == nil then
                sendThemedToColor("Введите целое неотрицательное число без разделителей.", callbackColor or playerColor, {1,0.4,0.3})
                return
            end
            setResourceCounterValue(id, amount, callbackColor or playerColor)
        end
    )
end

function click_resource_counter_value(id, playerColor, altClick)
    local data = RESOURCE_COUNTER_BY_ID[id]
    if data == nil then return end
    if altClick then
        if isResourceCounterLocked(data) then
            notifyPlayerOrAll("Счётчик «" .. getResourceCounterName(data) .. "» заблокирован.", playerColor, {1,0.65,0.3})
            return
        end
        showResourceCounterInputDialog(id, playerColor)
        return
    end

    -- Просмотр не меняет состояние и доступен даже при заблокированном счётчике.
    local message = formatPublicCharacterHeader(playerColor) .. ": " .. getResourceCounterName(data) ..
        ": [FFDD55][b]" .. tostring(sheetState.counters[id] or 0) .. "[/b][-]"
    sendThemedToAll(message, getMessageColor())
end

function click_resource_counter_step(id, delta, playerColor)
    local data = RESOURCE_COUNTER_BY_ID[id]
    if data == nil then return end
    if isResourceCounterLocked(data) then
        notifyPlayerOrAll("Счётчик «" .. getResourceCounterName(data) .. "» заблокирован.", playerColor, {1,0.65,0.3})
        return
    end
    local current = tonumber(sheetState.counters[id]) or 0
    setResourceCounterValue(id, math.max(0, current + delta), playerColor)
end

function createResourceCounterControls()
    for _, data in ipairs(SHEET_LAYOUT.resource_counters) do
        local id = data.id
        local locked = isResourceCounterLocked(data)
        local valueFuncName = "resourceCounterValue_" .. id
        self.setVar(valueFuncName, function(_, playerColor, altClick)
            click_resource_counter_value(id, playerColor, altClick)
        end)
        createRegisteredButton("resource_counter_value:" .. id, {
            click_function = valueFuncName,
            function_owner = self,
            label = (data.display_prefix or "") .. tostring(sheetState.counters[id] or 0),
            position = data.value_pos,
            scale = buttonScale,
            width = data.value_width or 600,
            height = data.value_height or 300,
            font_size = data.value_font_size or (data.id == "solars" and 160 or 180),
            color = locked and {0.62,0.62,0.62} or buttonColor,
            font_color = (id == "corruption") and getCorruptionDigitColor() or buttonFontColor,
            tooltip = locked
                and (getResourceCounterName(data) .. ": ЛКМ — показать значение в общем чате; ПКМ — изменение запрещено блокировкой.")
                or ("ЛКМ — показать значение в общем чате; ПКМ — задать точное значение."),
        })

        for i, step in ipairs(data.steps or {}) do
            local stepIndex = i
            local stepDelta = step.delta
            local stepLabel = step.label
            local stepPosition = step.pos
            local stepFuncName = "resourceCounterStep_" .. id .. "_" .. stepIndex
            self.setVar(stepFuncName, function(_, playerColor)
                click_resource_counter_step(id, stepDelta, playerColor)
            end)
            createRegisteredButton("resource_counter_step:" .. id .. ":" .. stepIndex, {
                click_function = stepFuncName,
                function_owner = self,
                label = stepLabel,
                position = stepPosition,
                scale = buttonScale,
                width = step.button_width or data.step_button_width or 240,
                height = step.button_height or data.step_button_height or 300,
                font_size = 160,
                color = locked and {0.62,0.62,0.62} or buttonColor,
                font_color = buttonFontColor,
                tooltip = locked and "Счётчик заблокирован." or ("Изменить «" .. getResourceCounterName(data) .. "» на " .. formatSigned(stepDelta) .. "."),
            })
        end
    end
end

-- Ключ кнопки броска: по цели проверки либо по числу граней служебного кубика.
local function rollKey(data)
    return "roll:" .. tostring(data.target_id or ("d" .. tostring(data.sides)))
end

-- Формирует динамическую подсказку для кнопки броска. Подсказка зависит от
-- текущего производного значения и активного ситуационного модификатора.
-- Название проверки для подсказки: характеристика — свой цвет, умение и специализация — цвет материнской.
function getRollTitleForTarget(targetId)
    if type(targetId) ~= "string" then return nil end
    local charKey = targetId:match("^cur_(%a+)$")
    if charKey ~= nil then
        for _, ch in ipairs(IM_CHARACTERISTICS) do
            if ch.key == charKey then return ch.label, getCharacteristicHex(charKey) end
        end
        return nil
    end
    local skill = IM_SKILL_BY_KEY[targetId:match("^tot_([%w_]+)$") or ""]
    if skill == nil then
        local index = tonumber(targetId:match("^spec_total_(%d+)$"))
        if index == nil then return nil end
        local base = findIMSkillByKey(getSpecSkillKey(index))
        if base == nil then return nil end
        local name = tostring(getTextboxValueById("spec_name_" .. index) or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if name == "" then name = "…" end
        return "Специализация: " .. name .. " (" .. base.label .. ")",
            getCharacteristicHex(tostring(base.characteristic_id):match("^cur_(%a+)$"))
    end
    return skill.label, getCharacteristicHex(tostring(skill.characteristic_id):match("^cur_(%a+)$"))
end

function getRollTooltip(data)
    local text = getRollTooltipBody(data)
    if data == nil or data.sides ~= nil then return text end
    local title, hex = getRollTitleForTarget(data.target_id)
    if title == nil or hex == nil then return text end
    return "[" .. hex .. "][b]" .. title .. "[/b][-]\n" .. text
end

function getRollTooltipBody(data)
    if data == nil then return "Физический бросок кубиков TTS." end

    if data.sides ~= nil then
        return "Физический бросок d" .. tostring(data.sides) .. ". Кубики остаются на столе на несколько секунд."
    end

    local baseTarget = data.target_id and getNumericTextboxValue(data.target_id) or nil
    if baseTarget == nil and data.target_id ~= nil then
        baseTarget = tonumber(getDisplayValueById(data.target_id))
    end

    if baseTarget == nil then
        return "Проверка d100. Целевое значение пока не задано. ЛКМ — бросок; ПКМ — выбор условия."
    end

    local modifier = tonumber(sheetState.rollModifier) or 0
    local net = math.floor(tonumber(sheetState.rollAdvantage) or 0)
    local target, extra = computeEffectiveTarget(baseTarget, modifier, net)

    if modifier == 0 and net == 0 then
        return string.format("Проверка d100. Цель: %d. ЛКМ — бросок; ПКМ — выбор условия.", target)
    end

    local text = string.format("Физический d100. База %d", baseTarget)
    if modifier ~= 0 then text = text .. ", " .. describeModifier(modifier) end
    if net ~= 0 then
        text = text .. ", " .. describeAdvantage(net)
        if extra ~= 0 then text = text .. " (" .. formatSigned(extra) .. ")" end
    end
    return text .. string.format(", итоговая цель %d. ЛКМ — бросок; ПКМ — выбор условия.", target)
end



-- Сигнатура содержит только входы, от которых зависит tooltip. При совпадении
-- сигнатуры getRollTooltip() даже не вызывается; при изменении редактируем кнопку
-- только если новый текст действительно отличается от прежнего.
local function getRollTooltipSignature(data)
    if data == nil then return "nil" end
    if data.sides ~= nil then return "sides:" .. tostring(data.sides) end

    local targetId = tostring(data.target_id or "")
    local baseTarget = data.target_id and getNumericTextboxValue(data.target_id) or nil
    if baseTarget == nil and data.target_id ~= nil then
        baseTarget = tonumber(getDisplayValueById(data.target_id))
    end
    local titleKey = tostring((getRollTitleForTarget(data.target_id)) or "")
    return table.concat({
        targetId,
        titleKey,
        tostring(baseTarget == nil and "—" or baseTarget),
        tostring(tonumber(sheetState.rollModifier) or 0),
        tostring(math.floor(tonumber(sheetState.rollAdvantage) or 0)),
    }, "\31")
end

function getRollButtonColor(data)
    local id = tostring(data.target_id or ""):gsub("^cur_", "adv_"):gsub("^tot_", "adv_"):gsub("^spec_total_", "spec_adv_")
    return getCharacteristicFieldColor(id) or buttonColor
end

local function refreshOneRollTooltip(key, data)
    local signature = getRollTooltipSignature(data)
    local cached = rollTooltipCache[key]
    if cached ~= nil and cached.signature == signature then return false end

    local tooltip = getRollTooltip(data)
    rollTooltipCache[key] = {signature = signature, tooltip = tooltip}
    if cached == nil or cached.tooltip ~= tooltip then
        editButtonByKey(key, {tooltip = tooltip, color = getRollButtonColor(data)})
        return true
    end
    return false
end

cacheInitialRollTooltip = function(key, data, tooltip)
    rollTooltipCache[key] = {
        signature = getRollTooltipSignature(data),
        tooltip = tooltip,
    }
end

-- Обновляет не более пяти нативных подсказок за кадр: TTS editButton дороже
-- вычисления текста, а смена общего модификатора затрагивает до 39 бросков.
local function processRollTooltipQueue(generation)
    if generation ~= rollTooltipQueueGeneration then return end

    for _ = 1, 5 do
        -- table.remove(queue, 1) errors in Lua/MoonSharp when the queue is empty.
        -- The final batch may contain fewer than five entries, so check first.
        if #rollTooltipQueue == 0 then break end
        local key = table.remove(rollTooltipQueue, 1)
        if key == nil then break end
        local data = rollTooltipPending[key]
        rollTooltipPending[key] = nil
        if data ~= nil then refreshOneRollTooltip(key, data) end
    end

    if #rollTooltipQueue > 0 then
        Wait.frames(function() processRollTooltipQueue(generation) end, 1)
    else
        rollTooltipRefreshQueued = false
    end
end

local function queueRollTooltip(key, data)
    if rollTooltipPending[key] == nil then
        rollTooltipQueue[#rollTooltipQueue + 1] = key
    end
    -- При повторном изменении до обработки оставляем одну запись с актуальными входами.
    rollTooltipPending[key] = data
end

-- targetIds=nil — обновить все подсказки после смены общих модификаторов;
-- иначе затрагиваются только броски по переданным Current/Total id.
-- Нативные editButton разносим по кадрам, не блокируя один кадр десятками вызовов.
function updateRollTooltips(targetIds)
    if sheetState == nil then return end
    for _, data in ipairs(SHEET_LAYOUT.roll) do
        if data.sides == nil and (targetIds == nil or targetIds[data.target_id] == true) then
            queueRollTooltip(rollKey(data), data)
        end
    end
    for i = 1, SPECIALIZATION_COUNT do
        local targetId = "spec_total_" .. i
        if targetIds == nil or targetIds[targetId] == true then
            queueRollTooltip("spec_roll:" .. i, {target_id = targetId})
        end
    end

    if #rollTooltipQueue > 0 and not rollTooltipRefreshQueued then
        rollTooltipRefreshQueued = true
        local generation = rollTooltipQueueGeneration
        Wait.frames(function() processRollTooltipQueue(generation) end, 1)
    end
end

function createRoll()
    for i, data in ipairs(SHEET_LAYOUT.roll) do
        local funcName = "roll"..i
        self.setVar(funcName, function(_, player_color, altClick) click_roll(i, player_color, altClick) end)
        local tooltip = getRollTooltip(data)
        cacheInitialRollTooltip(rollKey(data), data, tooltip)

        createRegisteredButton(rollKey(data), {
            click_function = funcName,
            function_owner = self,
            label          = data.button_label or "d100",
            position       = data.pos,
            scale          = buttonScale,
            width          = data.width or 300,
            height         = 300,
            font_size      = data.font_size or 180,
            color          = getRollButtonColor(data),
            font_color     = buttonFontColor,
            tooltip        = tooltip,
        })
    end
end

--=====================================================================
-- ЗАГРУЗКА ЛИСТА
--=====================================================================

-- Создаёт все элементы листа. Индексы запоминает реестр (см. createRegistered*), поэтому
-- порядок важен только для наложения: то, что создано позже, лежит поверх.
rebuildInterface = function()
    resetUI()
    createTextbox()
    IMTalent.createButtons()
    IMCorruption.buttons()
    createResourceCounterControls()
    createXpCurrentControl()
    createXpSpentControl()
    createRoll()
    createModifierControls()
    createSpecializationSelectors()
    createSpecializationRollControls()
    createFateControls()
    createDisplay()
    createRollOptionControls()
    -- Чекбоксы создаются после Input и остальных кнопок, оставаясь доступными.
    createInputLockCheckboxes()
end

function onLoad(saved_data)
    -- До завершения инициализации другие объекты не должны регистрироваться.
    pcall(function() self.setVar("IM_SHEET1_READY", false) end)
    if type(IMTalent.resetTransient) == "function" then IMTalent.resetTransient() end
    sheetState = loadState(saved_data)
    -- При каждом открытии карты поля снова закрыты для ручного ввода.
    IMTalent.restoreCatalogEffects()
    -- Содержимое и lockSnap сохраняются; меняется только состояние групп.
    sheetState.locks = sheetState.locks or {}
    for _, group in ipairs(LOCK_GROUPS) do
        sheetState.locks[group.key] = true
    end
    sheetState.snapshotRevision = math.max(0, math.floor(tonumber(sheetState.snapshotRevision) or 0)) + 1
    lastSnapshotContent = nil
    lockSnap.takeAll()
    updatingSkillTotals = false

    -- Вычисляемые поля считаются ДО создания интерфейса, поэтому кнопки сразу
    -- получают верные подписи и подсказки без повторных обновлений.
    displayValues = {}
    computeDerivedValues()
    syncWoundsCounter(false)
    if syncPublishedSnapshotRevision ~= nil then syncPublishedSnapshotRevision() end

    -- Публикуем API версии через TTS Object.getVar(), которым пользуется лист №2.
    pcall(function() self.setVar("IM_SHEET1_API", IM_SHEET1_API) end)
    pcall(function() self.setVar("IM_SHEET1_REVISION_API", true) end)
    pcall(function() self.setVar("IM_SHEET1_BONUS_SL", true) end)
    pcall(function() self.setVar("IM_SHEET1_ADJUST_SL", true) end)
    pcall(function() self.setVar("IM_SHEET1_FATE_API", true) end)
    pcall(function() self.setVar("IM_SHEET1_SESSION_API", true) end)
    pcall(function() self.setVar("IM_SHEET1_COMMIT_HOOK", true) end)
    pcall(function() self.setVar("IM_SHEET1_MESSAGE_COLOR_API", true) end)
    pcall(function() self.setVar("IM_SHEET1_PSY_PRECOGNITION_API", true) end)
    rebuildInterface()

    checkCorruptionThreshold()
    updateModifierButtonVisuals()
    updateRollOptionVisuals()
    IM_S1_getUIStats()

    updateSave()
    createDiceSpawnContextMenu()
    -- Флаг готовности выставляется последним: sheetState, UI и API уже инициализированы.
    pcall(function() self.setVar("IM_SHEET1_READY", true) end)
end


--=====================================================================
-- ПУБЛИЧНЫЙ API ДЛЯ ЛИСТА №2 (v34). Совместим с requestTest/requestDice v0.7.x.
--=====================================================================
-- Снимок для листа №2: характеристики, бонусы, умения, специализации, счётчики ран и лимиты.
-- Getter не изменяет состояние; заполнение/ограничение ран выполняется отдельной синхронизацией.
local SNAPSHOT_BONUS_KEYS = {"str", "tgh", "wil", "ag", "per", "ws", "bs"}

-- Сравнивает небольшие plain-table снимки без JSON-кодирования.
local function snapshotValuesEqual(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for key, value in pairs(a) do
        if not snapshotValuesEqual(value, b[key]) then return false end
    end
    for key in pairs(b) do
        if a[key] == nil then return false end
    end
    return true
end

-- Лёгкий read-only снимок: только счётчики и лимиты, без умений и специализаций.
function IM_API_getCountersSnapshot()
    local woundsMax = getMaxWounds()
    local fateCurrent, fateTotal = getFateValues()
    local fate = {current = fateCurrent, total = fateTotal}
    return {
        counters = {wounds = sheetState.sharedCounters.wounds or 0, critical_wounds = sheetState.sharedCounters.critical_wounds or 0,
            fate = fate},
        fate = fate,
        limits = {wounds = woundsMax, critical_wounds = getCriticalWoundsLimit(), corruption = getCorruptionThreshold()},
    }
end

local function buildSnapshotContent()
    local name = getCharacterName()
    local skills = {}
    for _, skill in ipairs(IM_SKILL_TOTALS) do
        local v = tonumber(getDisplayValueById("tot_" .. skill.key))
        if v ~= nil then skills[skill.key] = v end
    end
    local specs = {}
    for i = 1, SPECIALIZATION_COUNT do
        local n = tostring(getTextboxValueById("spec_name_" .. i) or "")
        local v = tonumber(getDisplayValueById("spec_total_" .. i))
        if n ~= "" then specs[#specs + 1] = {name = n, total = v, skill = getSpecSkillKey(i)} end
    end
    local woundsMax = getMaxWounds()
    local fateCurrent, fateTotal = getFateValues()
    local fate = {current = fateCurrent, total = fateTotal}
    local characteristics, bonus, bonuses = {}, {}, {}
    for _, ch in ipairs(IM_CHARACTERISTICS) do
        characteristics[ch.key] = tonumber(getDisplayValueById(ch.current_id))
    end
    for _, key in ipairs(SNAPSHOT_BONUS_KEYS) do
        local value = characteristics[key]
        local b = value ~= nil and math.floor(value / 10) or nil
        bonus[key] = b
        bonuses[key] = b -- то же под именем во множественном числе — для вызывающих, которые ждут bonuses
    end
    return {
        name = name,
        playerColor = IMSheetOwnerColor.normalize(sheetState.playerColor),
        characteristics = characteristics,
        bonus = bonus,
        bonuses = bonuses,
        skills = skills,
        specs = specs,
        counters = {wounds = sheetState.sharedCounters.wounds or 0, critical_wounds = sheetState.sharedCounters.critical_wounds or 0,
            fate = fate},
        fate = fate,
        limits = {wounds = woundsMax, critical_wounds = getCriticalWoundsLimit(), corruption = getCorruptionThreshold()},
    }
end

-- Синхронизация опубликованного содержимого и его ревизии выполняется при изменении
-- состояния/сохранении, а не при чтении IM_API_snapshot(). Возвращает true, если данные изменились.
syncPublishedSnapshotRevision = function()
    if sheetState == nil then return false end
    -- Страховочная синхронизация: getter остаётся чистым даже при вызовах API вне UI.
    local _, woundsChanged = syncWoundsCounter(false)
    local content = buildSnapshotContent()
    local changed = lastSnapshotContent ~= nil and not snapshotValuesEqual(lastSnapshotContent, content)
    if changed then
        sheetState.snapshotRevision = math.max(0, math.floor(tonumber(sheetState.snapshotRevision) or 0)) + 1
        saveDirty = true
    end
    if woundsChanged then saveDirty = true end
    lastSnapshotContent = content
    return changed
end

-- Дешёвый getter ревизии: не строит и не копирует содержимое снимка.
function IM_API_revision()
    if type(sheetState) ~= "table" then return 0 end
    return math.max(1, math.floor(tonumber(sheetState.snapshotRevision) or 1))
end

-- Read-only API: не меняет счётчики, revision, saveDirty и не будит лист №2.
function IM_API_snapshot()
    local content = buildSnapshotContent()
    content.revision = math.max(1, math.floor(tonumber(sheetState.snapshotRevision) or 1))
    return content
end

-- Read-only combat query: «Непримечательный» prevents superiority loss when
-- its owner receives a critical wound or dies. Keep this out of the general
-- snapshot so routine Sheet 1 → Sheet 2 synchronization stays lightweight.
function IM_API_phenomenonTalentModifier()
    return IMTalent.getAutomationMode() ~= "off" and IMTalent.hasTalent("inq_talent_19") and -10 or 0
end

function IM_API_hasUnremarkableTalent()
    return type(IMTalent) == "table" and IMTalent.hasTalent("talent_091") == true
end

-- Наличие таланта не определяет число приобретений: строки листа не хранят ранг.
function IM_API_hasCounterattackTalent()
    return type(IMTalent) == "table" and IMTalent.hasTalent("talent_019") == true
end

-- Публичные изменяющие вызовы доступны только объекту листа 2, который был
-- зарегистрирован по GUID и публикует совместимый IM_S2_API. В TTS Object.call
-- не передаёт вызывающий объект как доверенную метаинформацию, поэтому GUID —
-- защита от случайных/устаревших вызовов, а не криптографическая граница безопасности.
do
    local IM_SHEET2_API_MIN = 3

    local function getCompatibleSheet2Object(guid)
        if type(guid) ~= "string" or guid == "" then return nil, "invalid_guid" end
        local ok, obj = pcall(function() return getObjectFromGUID(guid) end)
        if not ok or obj == nil then return nil, "not_found" end
        local okId, objectGuid = pcall(function() return obj.getGUID() end)
        if not okId or objectGuid ~= guid then return nil, "invalid_object" end
        local okDestroyed, destroyed = pcall(function() return obj.isDestroyed() end)
        if okDestroyed and destroyed == true then return nil, "not_found" end
        local okApi, api = pcall(function() return obj.getVar("IM_S2_API") end)
        if not okApi or tonumber(api) == nil or tonumber(api) < IM_SHEET2_API_MIN then
            return nil, "incompatible_sheet2"
        end
        return obj
    end

    local function isRegisteredSheet2Call(args)
        if type(args) ~= "table" or type(args.guid) ~= "string" or args.guid == "" then return false end
        local linkedGuid = type(sheetState) == "table" and sheetState.linkedSheet2Guid or ""
        if linkedGuid == "" or args.guid ~= linkedGuid then return false end
        local obj = getLinkedSheet2()
        if obj == nil then return false end
        local okApi, api = pcall(function() return obj.getVar("IM_S2_API") end)
        return okApi and tonumber(api) ~= nil and tonumber(api) >= IM_SHEET2_API_MIN
    end

    function IM_API_register(args)
        -- Static API flags are published on load. Keep the current event contract until registration succeeds.
        if type(args) ~= "table" or type(args.guid) ~= "string" or args.guid == "" then
            return {ok = false, error = "invalid_guid"}
        end
        local obj, objectError = getCompatibleSheet2Object(args.guid)
        if obj == nil then return {ok = false, error = objectError or "incompatible_sheet2"} end

        local currentGuid = type(sheetState) == "table" and sheetState.linkedSheet2Guid or ""
        if currentGuid ~= "" and currentGuid ~= args.guid then
            local currentObject = getCompatibleSheet2Object(currentGuid)
            if currentObject ~= nil then
                -- Клонированный лист 1 копирует GUID исходного листа 2. Это
                -- не активная занятость, если исходный лист 2 уже связан с
                -- ДРУГИМ листом 1. Проверяем обратную ссылку, а не только
                -- существование объекта по старому GUID.
                local statusOk, status = pcall(function()
                    return currentObject.call("IM_S2_getLinkState")
                end)
                if not statusOk or type(status) ~= "table" or status.guid ~= currentGuid
                    or type(status.linkGuid) ~= "string" then
                    return {ok = false, error = "registration_state_unavailable"}
                end
                local ownGuidOk, ownGuid = pcall(function() return self.getGUID() end)
                if not ownGuidOk or type(ownGuid) ~= "string" or ownGuid == "" then
                    return {ok = false, error = "sheet1_guid_unavailable"}
                end
                if status.linkGuid == ownGuid then
                    return {ok = false, error = "already_linked"}
                end
                -- Иначе прежняя запись — скопированный/устаревший указатель;
                -- её можно атомарно заменить новой регистрацией.
            end
        end

        sheetState.linkedSheet2Guid = args.guid
        linkedSheet2Object = obj
        local stunEventOk, supportsStunEvent = pcall(function() return obj.getVar("IM_S2_STUN_EVENT_API") end)
        local stunEventCapability = IMMASTER_MODE ~= true and stunEventOk and supportsStunEvent == true
        pcall(function() self.setVar("IM_SHEET1_STUN_EVENT_API", stunEventCapability == true) end)
        updateSave()
        return {ok = true, api = IM_SHEET1_API, capabilities = {
            adjustSL = true, fateAPI = true, commitHook = true, bonusSL = true,
            messageColor = true, stunEvent = stunEventCapability == true, psychicPrecognition = true,
        }}
    end

    function IM_API_onConditionApplied(args)
        if not isRegisteredSheet2Call(args) then return {ok=false, error="unregistered_sheet2"} end
        if IMMASTER_MODE == true then return {ok=true, ignored=true, reason="master_mode"} end
        local sender = getLinkedSheet2()
        local capabilityOk, eventCapability = pcall(function() return sender.getVar("IM_S2_STUN_EVENT_API") end)
        if not capabilityOk or eventCapability ~= true then
            return {ok=false, error="unsupported_sheet2_capability"}
        end
        if type(IMTalent) ~= "table" or type(IMTalent.handleStunnedEvent) ~= "function" then
            return {ok=false, error="stunned_event_handler_unavailable"}
        end
        return IMTalent.handleStunnedEvent(args)
    end

    function IM_API_grantExperience(args)
        if IMMASTER_MODE == true or not isRegisteredSheet2Call(args) then
            return {ok = false, error = "unregistered_sheet2"}
        end
        local amount = args.amount
        if type(amount) ~= "number" or amount < 1 or amount > 1000000 or amount ~= math.floor(amount) then
            return {ok = false, error = "invalid_experience"}
        end
        return {ok = addFreeExperience(amount, "Black"), current = getXpCurrent()}
    end

    function IM_API_newSession(args)
        if not isRegisteredSheet2Call(args) then return {ok = false, error = "unregistered_sheet2"} end
        if type(args.token) ~= "string" or #args.token < 1 or #args.token > 96 then
            return {ok = false, error = "invalid_token"}
        end
        local current, total = getFateValues()
        if sheetState.lastSessionToken == args.token then
            return {ok = true, already = true, current = current, total = total}
        end
        setTextboxValueById("fate_current", total)
        sheetState.lastSessionToken = args.token
        updateSave()
        current, total = getFateValues()
        return {ok = true, already = false, current = current, total = total}
    end

    function IM_API_unregister(args)
        if type(args) ~= "table" or type(args.guid) ~= "string" or args.guid == "" then return false end
        if type(sheetState) ~= "table" or type(sheetState.linkedSheet2Guid) ~= "string" then
            return false
        end
        local currentGuid = sheetState.linkedSheet2Guid
        -- Идемпотентная отвязка: если эта связь уже отсутствует либо запись
        -- принадлежит другому листу 2 (например, после клонирования пары),
        -- запрос считается успешно выполненным, но чужую связь не меняет.
        if currentGuid == "" or currentGuid ~= args.guid then return true end
        sheetState.linkedSheet2Guid = ""
        linkedSheet2Object = nil
        pcall(function() self.setVar("IM_SHEET1_STUN_EVENT_API", false) end)
        updateSave()
        return true
    end


function IM_API_adjustCounter(args)
    if not isRegisteredSheet2Call(args) then return {ok=false,error="unregistered_sheet2"} end
    if type(args) ~= "table" then return {ok=false,error="invalid_args"} end
    local id = args.id
    local delta = tonumber(args.delta)
    if delta == nil or delta ~= delta or delta == math.huge or delta == -math.huge then
        return {ok=false,error="invalid_delta"}
    end
    local corruptionValue, corruptionApplied, woundsApplied
    local overkillAdded = 0
    if id == "corruption" then
        local current = math.max(0, math.floor(tonumber(sheetState.counters.corruption) or 0))
        local nextValue = math.max(0, current + IMCorruption.amount(math.floor(delta),args.warpBreach))
        corruptionApplied=nextValue-current
        setResourceCounterValue("corruption", nextValue, args.color, true)
        corruptionValue = tonumber(sheetState.counters.corruption) or 0
        if corruptionValue ~= nextValue then
            return {ok=false,error="counter_update_failed"}
        end
    elseif id == "wounds" then
        local maxWounds = getMaxWounds()
        if maxWounds == nil then return {ok=false,error="wound_limit_unavailable"} end
        if delta > 0 then
            local conditionMods = IM_API_getModifiers({request = "healing"})
            if type(conditionMods) ~= "table" or conditionMods.apiError == true then
                return {ok=false,error="condition_service_unavailable"}
            end
            if conditionMods.blockNormalHealing == true then
                return {ok=false,error="bleeding_prevents_healing"}
            end
        end
        if sheetState.sharedCounters.wounds == nil then sheetState.sharedCounters.wounds = maxWounds end
        local before = math.max(0, math.floor(tonumber(sheetState.sharedCounters.wounds) or 0))
        local step = math.floor(delta)
        local requested = before + step
        -- Отрицательный остаток — та часть ручного уменьшения, которая вышла за 0.
        -- Возвращаем её листу 2; сами раны по-прежнему ограничены диапазоном 0..maxWounds.
        overkillAdded = math.max(0, -requested)
        sheetState.sharedCounters.wounds = math.max(0, math.min(maxWounds, requested))
        woundsApplied = sheetState.sharedCounters.wounds - before
    elseif id == "critical_wounds" then
        sheetState.sharedCounters.critical_wounds = math.max(0, sheetState.sharedCounters.critical_wounds + math.floor(delta))
    elseif id == "fate_current" or id == "fate_total" then
        local currentBefore, totalBefore = getFateValues()
        local current, total, fateError = changeFateCounters(currentBefore, totalBefore, id, "adjust", delta)
        if fateError ~= nil then return {ok=false,error=fateError} end
        setTextboxValueById("fate_current", tostring(current))
        setTextboxValueById("fate_total", tostring(total))
        overkillAdded = 0
    else return {ok=false,error="unknown_counter"} end
    updateSave() -- сам будит лист 2 на следующем кадре
    if id == "fate_current" or id == "fate_total" then printFateBalance(args.color) end
    local result = {ok=true, counters=IM_API_getCountersSnapshot().counters, overkillAdded=overkillAdded, woundsApplied=woundsApplied}
    if corruptionValue ~= nil then result.corruption = corruptionValue result.corruptionApplied=corruptionApplied end
    return result
end

-- Атомарно сжигает одно очко Судьбы: Current и Total уменьшаются на 1.
-- Используется листом 2 для особого исхода Фиаско при чтении Таро.
function IM_API_burnFatePoint(args)
    if not isRegisteredSheet2Call(args) then return {ok=false,error="unregistered_sheet2"} end
    if type(args) ~= "table" then return {ok=false,error="invalid_args"} end
    local currentBefore, totalBefore = getFateValues()
    local current, total, fateError = changeFateCounters(currentBefore, totalBefore,
        "fate_current", "adjust", -1)
    if fateError ~= nil then return {ok=false,error=fateError} end
    current, total, fateError = changeFateCounters(current, total, "fate_total", "adjust", -1)
    if fateError ~= nil then return {ok=false,error=fateError} end
    setTextboxValueById("fate_current", tostring(current))
    setTextboxValueById("fate_total", tostring(total))
    updateSave()
    printFateBalance(args.color)
    local counters = IM_API_getCountersSnapshot()
    return {ok=true,counters=type(counters) == "table" and counters.counters or nil}
end

function IM_API_setCounter(args)
    if not isRegisteredSheet2Call(args) then return {ok=false,error="unregistered_sheet2"} end
    if type(args) ~= "table" or tonumber(args.value) == nil then return {ok=false,error="invalid_args"} end
    if args.id == "wounds" then
        local maxWounds = getMaxWounds()
        if maxWounds == nil then return {ok=false,error="wound_limit_unavailable"} end
        local current = tonumber(sheetState.sharedCounters.wounds) or 0
        if tonumber(args.value) > current then
            local conditionMods = IM_API_getModifiers({request = "healing"})
            if type(conditionMods) ~= "table" or conditionMods.apiError == true then
                return {ok=false,error="condition_service_unavailable"}
            end
            if conditionMods.blockNormalHealing == true then return {ok=false,error="bleeding_prevents_healing"} end
        end
        sheetState.sharedCounters.wounds = math.max(0, math.min(maxWounds, math.floor(tonumber(args.value))))
    elseif args.id == "critical_wounds" then
        sheetState.sharedCounters.critical_wounds = math.max(0, math.floor(tonumber(args.value)))
    elseif args.id == "fate_current" or args.id == "fate_total" then
        local currentBefore, totalBefore = getFateValues()
        local current, total, fateError = changeFateCounters(currentBefore, totalBefore, args.id, "set", args.value)
        if fateError ~= nil then return {ok=false,error=fateError} end
        setTextboxValueById("fate_current", tostring(current))
        setTextboxValueById("fate_total", tostring(total))
    else return {ok=false,error="unknown_counter"} end
    updateSave() -- сам будит лист 2 на следующем кадре
    if args.id == "fate_current" or args.id == "fate_total" then printFateBalance(args.color) end
    return {ok=true, counters=IM_API_getCountersSnapshot().counters}
end

function IM_API_applyDamage(args)
    if not isRegisteredSheet2Call(args) then return {ok=false,error="unregistered_sheet2"} end
    if type(args) ~= "table" then return {ok=false,error="invalid_args"} end
    local amount = tonumber(args.amount)
    if amount == nil or amount < 0 then return {ok=false,error="invalid_amount"} end
    amount = math.floor(amount)
    local maxWounds = getMaxWounds()
    if maxWounds == nil then return {ok=false,error="wound_limit_unavailable"} end
    if sheetState.sharedCounters.wounds == nil then sheetState.sharedCounters.wounds = maxWounds end
    local before = sheetState.sharedCounters.wounds
    local applied = math.min(before, amount)
    sheetState.sharedCounters.wounds = math.max(0, before - amount)
    local overkill = math.max(0, amount - before)
    -- Критическая рана возникает от критического попадания, либо от урона,
    -- который превысил оставшиеся обычные раны. Кровотечение имеет отдельное
    -- правило: критическая рана появляется при потере последней обычной раны.
    -- Счётчик критических ран увеличится после броска 1к10 на листе №2.
    local criticalRequired = args.nonlethal ~= true and ((args.criticalHit == true) or (overkill > 0))
    if args.kind == "bleeding" and amount > 0 and sheetState.sharedCounters.wounds == 0 then
        criticalRequired = true
        overkill = 0 -- урон от кровотечения прекращается после первой критической раны
    end
    updateSave()
    return {ok=true, applied=applied, remaining=sheetState.sharedCounters.wounds,
        criticalRequired=criticalRequired, criticalAdded=false, criticalWounds=sheetState.sharedCounters.critical_wounds,
        overkill=overkill, source=args.source, kind=args.kind}
end

function IM_API_getModifiers(args)
    local modifiers, err = getSecondSheetRollModifiers(args)
    if modifiers == nil then return {apiError=true, error=tostring(err or "linked_sheet_unavailable")} end
    return modifiers
end

-- Возвращает результат листу №2: вызывает args.replyFn на объекте args.replyGuid
-- с таблицей {tag, ok, payload}. Без replyGuid/replyFn ничего не делает.
local function imReply(args, payload, okFlag)
    if type(args) ~= "table" or type(args.replyGuid) ~= "string" or type(args.replyFn) ~= "string" then return end
    local ok, obj = pcall(function() return getObjectFromGUID(args.replyGuid) end)
    if ok and obj ~= nil then
        pcall(function() obj.call(args.replyFn, {tag=args.tag, ok=(okFlag ~= false), payload=payload}) end)
    end
end

function IM_API_rollDice(args)
    if not isRegisteredSheet2Call(args) then return false end
    if type(args) ~= "table" or type(args.groups) ~= "table" then return false end
    local ok = pcall(function()
        rollPhysicalDiceGroups(args.groups, function(results)
            if results.error == nil and args.silent ~= true then
                broadcastRollPair(formatDiceGroupsBroadcast(args, args.groups, results))
            end
            imReply(args, results, results.error == nil)
        end)
    end)
    return ok
end

-- Short-lived, one-use contexts for «Боевое предвиденье». The cache is deliberately
-- session-local: after a reload an old token cannot replay a check or spend a point twice.
function IMPrecognition.remember(args, rollConfig, result)
    if type(args) ~= "table" or args.psyRerollAvailable ~= true
        or type(args.guid) ~= "string" or args.guid == "" or type(result) ~= "table" then return nil end
    local rawTens = tonumber(result.original) and math.floor(tonumber(result.original) / 10) % 10 or nil
    local rawUnits = tonumber(result.original) and tonumber(result.original) % 10 or nil
    -- resolveTest may swap the two digits for Advantage/Disadvantage. The raw
    -- physical dice are carried by result.original before that post-roll step.
    if rawTens == nil or rawUnits == nil then return nil end
    IMPrecognition.sequence = IMPrecognition.sequence + 1
    local token = tostring(args.guid) .. ":psy:" .. tostring(IMPrecognition.sequence)
    local config = {
        baseTarget = tonumber(rollConfig.baseTarget) or 0,
        modifier = (tonumber(rollConfig.modifier) or 0) + (tonumber(rollConfig.savedModifier) or 0),
        advantage = (tonumber(rollConfig.advantage) or 0) + (tonumber(rollConfig.savedAdvantage) or 0),
        combat = rollConfig.combat == true,
        bonusSL = rollConfig.bonusSL,
        maxSL = rollConfig.maxSL,
        requiredRollMax = rollConfig.requiredRollMax,
        adjustSL = rollConfig.adjustSL,
        talentPacket = type(rollConfig.talentPacket) == "table" and rollConfig.talentPacket or nil,
    }
    IMPrecognition.cache[token] = {
        token = token, sheet2Guid = args.guid, config = config,
        tens = rawTens, units = rawUnits, originalValue = tonumber(result.value), busy = false,
    }
    IMPrecognition.order[#IMPrecognition.order + 1] = token
    while #IMPrecognition.order > 48 do
        local expired = table.remove(IMPrecognition.order, 1)
        IMPrecognition.cache[expired] = nil
    end
    return token
end

function IMPrecognition.finish(token,result)
    local action=IMPrecognition.direct[token]
    if not action then return false end
    IMPrecognition.direct[token]=nil
    IMPrecognition.cache[token]=nil
    if action.timer then pcall(Wait.stop,action.timer) end
    action.publish(result or action.original)
    return true
end

function IMPrecognition.offer(config,result,resourceToken,color,publish)
    local linked=getLinkedSheet2()
    if not linked then return false end
    local guid=linked.getGUID()
    local token=IMPrecognition.remember({guid=guid,psyRerollAvailable=true},config,result)
    if not token then return false end
    local action={guid=guid,original=result,publish=publish}
    IMPrecognition.direct[token]=action
    result.psyRerollToken=token
    local ok,opened=pcall(function()
        return linked.call("IM_S2_offerPrecognition",{actor=self.getGUID(),result=result,resourceToken=resourceToken,color=color})
    end)
    if IMPrecognition.direct[token]~=action then return true end
    if not ok or opened~=true then
        IMPrecognition.direct[token],IMPrecognition.cache[token]=nil,nil
        result.psyRerollToken=nil
        return false
    end
    -- На случай выгрузки Листа 2, где находится основной тайм-аут диалога.
    action.timer=Wait.time(function() IMPrecognition.finish(token) end,190)
    return true
end

function IMLuck.offer(context,color,resume)
    local linked=getLinkedSheet2()
    if not linked then return false end
    if IMLuck.pending then
        notifyPlayerOrAll("Завершите ожидающий выбор Удачи.",color,{1,0.8,0.3})
        return true
    end
    IMLuck.sequence=IMLuck.sequence+1
    local pending={token=IMLuck.sequence,guid=linked.getGUID(),resume=resume}
    IMLuck.pending=pending
    local ok,opened=pcall(function()
        return linked.call("IM_S2_offerLuckCheck",{actor=self.getGUID(),token=pending.token,context=context,color=color})
    end)
    if IMLuck.pending~=pending then return true end
    if not ok or opened~=true then
        IMLuck.pending=nil
        return false
    end
    pending.timer=Wait.time(function()
        if IMLuck.pending==pending then
            IMLuck.pending=nil
            pending.resume(0)
        end
    end,190)
    return true
end

function IM_API_luckCheckPending(args)
    if not isRegisteredSheet2Call(args) then return false end
    local pending=IMLuck.pending
    return pending~=nil and pending.token==args.token and pending.guid==args.guid
end

function IM_API_resumeLuckCheck(args)
    if not isRegisteredSheet2Call(args) then return false end
    local pending=IMLuck.pending
    if not pending or pending.token~=args.token or pending.guid~=args.guid
        or (args.amount~=-1 and args.amount~=0 and args.amount~=1) then return false end
    IMLuck.pending=nil
    if pending.timer then pcall(Wait.stop,pending.timer) end
    pending.resume(args.amount)
    return true
end

function IM_API_finishPrecognitionTest(args)
    if not isRegisteredSheet2Call(args) or type(args.token)~="string" or type(args.result)~="table" then return false end
    local action=IMPrecognition.direct[args.token]
    if not action or action.guid~=args.guid then return false end
    return IMPrecognition.finish(args.token,args.result)
end

function IM_API_rollTest(args)
    if not isRegisteredSheet2Call(args) then return false end
    if type(args) ~= "table" or tonumber(args.baseTarget) == nil then return false end
    local mods = type(args.conditionMods) == "table" and args.conditionMods or {}
    local context = type(args.testContext) == "table" and args.testContext or {}
    if mods.blockedAction == true or mods.blockedMovement == true then
        imReply(args, {blocked=true, reason=mods.reason or "active condition"}, false)
        return true
    end

    -- Снимок одноразовых модификаторов делается до расчёта временной Силы,
    -- как в прежней реализации публичного API.
    local savedModifier = math.floor(tonumber(sheetState.rollModifier) or 0)
    local savedAdvantage = math.floor(tonumber(sheetState.rollAdvantage) or 0)
    local modifier = math.floor(tonumber(args.modifier) or 0)
    local advantage = math.floor(tonumber(args.extraAdvantage) or 0)

    -- Силовая броня даёт +10 к значению Силы только на время подходящих тестов.
    local attr = context.attribute
    if attr == "str" or context.skill == "athletics" then
        local temporaryStrength, strengthError = IM_API_getTemporaryStrengthBonus()
        if temporaryStrength == nil then
            reportSheet1Error("IM_API_rollTest / временная Сила", strengthError)
            imReply(args, {error="temporary_strength_unavailable", detail=tostring(strengthError)}, false)
            return false
        end
        modifier = modifier + temporaryStrength
    end
    local conditionModifier = tonumber(mods.modifier) or 0
    -- requestTest листа 2 уже добавляет conditionModifier к baseTarget; внешние вызовы
    -- могут передать чистую базу и флаг baseTargetIncludesConditionModifier=false.
    if args.baseTargetIncludesConditionModifier == false then modifier = modifier + conditionModifier end
    advantage = advantage + (tonumber(mods.advantage) or 0)
    -- Контекст листа 2 проходит тот же сборщик; повторное применение на листе 2 не требуется.
    local talentPacket = IMTalent.collectForRoll(context)

    local broadcastLabel = args.label or context.label or context.name or context.skill or "Проверка листа №2"
    local broadcastPlayer = args.playerColor or args.player_color or args.color
    local rollConfig = {
        baseTarget = tonumber(args.baseTarget),
        savedModifier = savedModifier,
        savedAdvantage = savedAdvantage,
        modifier = modifier,
        advantage = advantage,
        sticky = sheetState.rollSticky == true,
        combat = args.combat == true,
        bonusSL = mods.bonusSL,
        adjustSL = mods.adjustSL,
        maxSL = mods.maxSL,
        requiredRollMax = mods.requiredRollMax,
        talentPacket = talentPacket,
        virtualDice = args.virtualDice == true
            and context.label == "Встречная проверка · Рефлексы"
            and context.combat ~= true,
        missingDiceMessage = "no_d100",
    }
    local accepted, requestError = executePercentileRollWithTalentChoice(rollConfig, broadcastPlayer, function(result)
        -- silent: результат выводит вызывающий лист (лист 2), иначе в чате был бы дублирующий результат.
        if args.psyRerollAvailable == true then
            local token = IMPrecognition.remember(args, rollConfig, result)
            if token ~= nil then result.psyRerollToken = token end
        end
        if args.silent ~= true then
            broadcastRollPair(formatPercentileBroadcast(broadcastLabel, broadcastPlayer, result))
        end
        imReply(args, result, true)
    end, function(err)
        imReply(args, {error=tostring(err)}, false)
    end, function(startError)
        imReply(args, {error=tostring(startError or "roll_start_failed")}, false)
    end)

    if not accepted then
        -- Отказ до принятия запроса возвращается вызывающему Sheet 2 синхронно;
        -- отдельный imReply здесь не нужен, чтобы не завершить pending дважды.
        return false
    end
    return true
end

-- «Боевое предвиденье»: заново бросает выбранный d10-разряд, затем повторно
-- применяет исходные модификаторы проверки. Преимущество/помеха вычисляются уже
-- по новой паре разрядов. Ресурсы талантов повторно не резервируются и не списываются.
function IM_API_rerollPercentileDice(args)
    if not isRegisteredSheet2Call(args) then return false end
    if type(args) ~= "table" or type(args.token) ~= "string" or args.token == ""
        or (args.dice ~= "tens" and args.dice ~= "units" and args.dice ~= "both") then return false end
    local record = IMPrecognition.cache[args.token]
    if type(record) ~= "table" or record.sheet2Guid ~= args.guid or record.busy == true then
        imReply(args, {error="precognition_token_unavailable"}, false)
        return true
    end
    record.busy = true
    local count = args.dice == "both" and 2 or 1
    local started, startError = pcall(function()
        local part=args.dice=="both" and "обе кости" or args.dice=="tens" and "десятки" or "единицы"
        printInfoToAll(formatPublicCharacterHeader(args.color or args.playerColor).." · Боевое предвиденье · переброс: "..part.." · "..count.."к10",getMessageColor())
        rollPhysicalDiceGroups({{name="psyReroll", diceType=10, diceCount=count}}, function(results)
            local values = type(results) == "table" and type(results.psyReroll) == "table"
                and results.psyReroll.values or nil
            local valid = type(values) == "table" and #values == count
            if valid then
                for i = 1, count do
                    local value = tonumber(values[i])
                    if value == nil or value ~= math.floor(value) or value < 1 or value > 10 then valid = false; break end
                end
            end
            if not valid or (type(results) == "table" and results.error ~= nil) then
                record.busy = false
                imReply(args, {error=(type(results) == "table" and results.error) or "invalid_d10_result"}, false)
                return
            end
            local tens, units = record.tens, record.units
            local function digit(value) value = math.floor(tonumber(value) or 0); return value == 10 and 0 or value end
            if args.dice == "tens" then tens = digit(values[1])
            elseif args.dice == "units" then units = digit(values[1])
            else tens, units = digit(values[1]), digit(values[2]) end
            local config = record.config
            local rerolled = resolveTest({
                baseTarget=config.baseTarget, modifier=config.modifier, advantage=config.advantage,
                tens=tens, units=units, combat=config.combat, bonusSL=config.bonusSL,
                maxSL=config.maxSL, requiredRollMax=config.requiredRollMax,
                adjustSL=config.adjustSL, talentPacket=config.talentPacket,
            })
            rerolled.psyRerollUsed = true
            rerolled.psyRerollDice = args.dice
            rerolled.psyRerollPreviousValue = record.originalValue
            IMPrecognition.cache[args.token] = nil
            imReply(args, rerolled, true)
        end)
    end)
    if not started then
        record.busy = false
        imReply(args, {error=tostring(startError or "reroll_start_failed")}, false)
        return false
    end
    return true
end

-- Временный бонус Силы от силовой брони (запрашивается у листа №2): применяется только к
-- конкретной проверке и не меняет базовые поля.
function IM_API_getTemporaryStrengthBonus()
    local guid = (sheetState and type(sheetState.linkedSheet2Guid) == "string")
        and sheetState.linkedSheet2Guid or ""
    if guid == "" then return 0 end -- работа без второго листа: бонус силовой брони отсутствует
    local obj = getLinkedSheet2()
    if obj == nil then
        local err = "связанный лист 2 (" .. guid .. ") недоступен"
        reportSheet1Error("IM_API_getTemporaryStrengthBonus", err)
        return nil, err
    end
    local ok, result = pcall(function() return obj.call("IM_S2_getTemporaryStrengthBonus") end)
    if not ok then
        reportSheet1Error("IM_API_getTemporaryStrengthBonus", result)
        return nil, tostring(result)
    end
    local bonus = tonumber(result)
    if bonus == nil then
        local err = "лист 2 вернул некорректный бонус временной Силы"
        reportSheet1Error("IM_API_getTemporaryStrengthBonus", err)
        return nil, err
    end
    return bonus
end

    function IM_API_notifyLinkedSheet2(args)
        if not isRegisteredSheet2Call(args) then return false end
        notifyLinkedSheet2Changed()
        return true
    end
end
-- ]]tcejbo gninwapS
