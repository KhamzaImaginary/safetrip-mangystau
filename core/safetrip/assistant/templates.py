"""Trilingual answer templates. Numbers are always filled from the engine or
the KB, never produced by a model."""
from __future__ import annotations

from datetime import datetime

from ..fmt import hhmm, num_text


def when(dt: datetime, ref: datetime) -> str:
    """HH:MM, plus the date when it is not the same day as `ref`."""
    s = hhmm(dt)
    return s if dt.date() == ref.date() else f"{s} ({dt.strftime('%d.%m')})"


def duration(minutes: int, lang: str) -> str:
    h, m = divmod(int(minutes), 60)
    if lang == "ru":
        if m == 0:
            if h == 1:
                return "один час"
            return f"{h} часа" if h % 10 in (2, 3, 4) and h % 100 not in (12, 13, 14) else f"{h} часов"
        return f"{m} мин" if h == 0 else f"{h} ч {m} мин"
    if lang == "kk":
        if m == 0:
            return "бір сағат" if h == 1 else f"{h} сағат"
        return f"{m} минут" if h == 0 else f"{h} сағат {m} минут"
    if m == 0:
        return "one hour" if h == 1 else f"{h} hours"
    return f"{m} min" if h == 0 else f"{h} h {m} min"


T = {
    "sunset_yes": {
        "ru": "Да. Расчётное прибытие в {arr}, закат в {sunset}. Запас времени — {margin}.",
        "kk": "Иә, сағат {arr}-де жетесіз. Күн {sunset}-де батады.",
        "en": "Yes. Arrival is at {arr}, {margin} before sunset.",
    },
    "sunset_no": {
        "ru": "Нет. Расчётное прибытие в {arr}, а закат в {sunset}: вы опоздаете на {late}.",
        "kk": "Жоқ, сағат {arr}-де жетесіз, ал күн {sunset}-де батады: {late} кешігесіз.",
        "en": "No. Arrival is at {arr}, {late} after sunset ({sunset}).",
    },
    "sunset_partial": {
        "ru": "Расчётное прибытие в «{target}» — {arr}.",
        "kk": "«{target}» нүктесіне шамамен {arr}-де жетесіз.",
        "en": "Estimated arrival at {target} is {arr}.",
    },
    "fuel_yes": {
        "ru": "Да. До «{target}» {dist} км, запас хода {range} км (с резервом 20% — {safe} км).",
        "kk": "Иә. «{target}» дейін {dist} км, жүріс қоры {range} км (20% резервпен — {safe} км).",
        "en": "Yes. {target} is {dist} km away and your range is {range} km ({safe} km keeping a 20% reserve).",
    },
    "fuel_no": {
        "ru": "Нет. До «{target}» {dist} км, а запас хода {range} км с резервом 20% — только {safe} км.",
        "kk": "Жоқ. «{target}» дейін {dist} км, ал 20% резервпен жүріс қоры тек {safe} км ({range} км-ден).",
        "en": "No. {target} is {dist} km away, but keeping a 20% reserve your {range} km range covers only {safe} km.",
    },
    "nearest_fuel": {
        "ru": "Ближайшая доступная заправка — {name}, {dist} км по дорогам.",
        "kk": "Ең жақын жанармай бекеті — {name}, жолмен {dist} км.",
        "en": "The nearest available fuel station is {name}, {dist} km by road.",
    },
    "field_rules": {"ru": "Правила посещения ({name}): {text}", "kk": "{name} — бару ережелері: {text}",
                    "en": "Visiting rules for {name}: {text}"},
    "field_hours": {"ru": "Часы работы ({name}): {text}", "kk": "{name} — жұмыс уақыты: {text}",
                    "en": "Opening hours for {name}: {text}"},
    "field_phone": {"ru": "Официальные контакты ({name}): {text}", "kk": "{name} — ресми байланыс: {text}",
                    "en": "Official contacts for {name}: {text}"},
    "field_description": {"ru": "{name}: {text}", "kk": "{name}: {text}", "en": "{name}: {text}"},
    "kb_generic": {"ru": "По данным базы ({name}): {text}", "kk": "База деректері бойынша ({name}): {text}",
                   "en": "According to the database ({name}): {text}"},
    "safety_lead": {"ru": "Безопасность поездки оценивается только проверкой маршрута, машины, группы и погоды.",
                    "kk": "Сапар қауіпсіздігі тек маршрутты, көлікті, топты және ауа райын тексеру арқылы бағаланады.",
                    "en": "Trip safety can only be judged by a trip check of route, vehicle, group and weather."},
    "no_info": {"ru":"В локальной базе нет сведений, чтобы ответить на этот вопрос.",
                "kk": "Жергілікті базада бұл сұраққа жауап беретін мәлімет жоқ.",
                "en": "The local database has no information to answer this."},
    "missing": {"ru": "Не хватает: {items}.", "kk": "Жетіспейді: {items}.", "en": "Missing: {items}."},
}

FIELD_NAMES = {
    "rules": {"ru": "правила посещения", "kk": "бару ережелері", "en": "visiting rules"},
    "hours": {"ru": "часы работы", "kk": "жұмыс уақыты", "en": "opening hours"},
    "phone": {"ru": "официальные контакты", "kk": "ресми байланыс", "en": "official contacts"},
    "description": {"ru": "описание", "kk": "сипаттама", "en": "description"},
}


def missing_label(item: str, lang: str) -> str:
    """Render a machine 'missing' key such as 'kb_record:Бозжыра' in `lang`."""
    kind, _, arg = item.partition(":")
    L = {
        "context.trip_id": ("идентификатор поездки (trip_id)", "сапар идентификаторы (trip_id)", "trip ID (trip_id)"),
        "context.node": ("текущее местоположение (узел графа)", "қазіргі орналасқан жер (граф түйіні)",
                         "current location (graph node)"),
        "context.target": ("пункт назначения", "баратын жер", "destination"),
        "context.now": ("текущее время", "қазіргі уақыт", "current time"),
        "place_name": ("название места", "орынның атауы", "the place name"),
        "fuel_stations": ("доступные заправки, привязанные к графу дорог",
                          "жол графына байланған қолжетімді жанармай бекеттері",
                          "available fuel stations linked to the road graph"),
        "trip_details": ("детали поездки (маршрут, машина, группа) для проверки рисков",
                         "тәуекелді тексеру үшін сапар мәліметтері (маршрут, көлік, топ)",
                         "trip details (route, vehicle, group) for a risk check"),
        "vehicle_fuel": ("запас хода и уровень топлива машины", "көліктің жүріс қоры мен жанармай деңгейі",
                         "the vehicle's range and fuel level"),
        "topic": ("сведения по этой теме в локальной базе", "жергілікті базада осы тақырып бойынша мәлімет",
                  "information on this topic in the local database"),
    }
    idx = {"ru": 0, "kk": 1, "en": 2}[lang]
    if item in L:
        return L[item][idx]
    if kind == "trip":
        return (f"данные поездки {arg}", f"{arg} сапарының деректері", f"data for trip {arg}")[idx]
    if kind == "kb_record":
        return (f"запись о месте «{arg}» в базе", f"базадағы «{arg}» орны туралы жазба",
                f"a database record for {arg}")[idx]
    if kind == "field":
        field, _, name = arg.partition(":")
        fname = FIELD_NAMES.get(field, {}).get(lang, field)
        return (f"{fname} для «{name}»", f"«{name}» үшін {fname}", f"{fname} for {name}")[idx]
    if kind == "sunset":
        return (f"время заката для {arg} (или координаты точки)", f"{arg} үшін күн бату уақыты (немесе нүкте координаттары)",
                f"the sunset time for {arg} (or the point's coordinates)")[idx]
    if kind == "route":
        a, _, b = arg.partition(">")
        return (f"путь {a}→{b} в графе дорог", f"жол графында {a}→{b} жолы", f"a path {a}→{b} in the road graph")[idx]
    return item


def render(key: str, lang: str, **kw) -> str:
    kw = {k: (num_text(v, lang) if isinstance(v, float) else v) for k, v in kw.items()}
    return T[key][lang].format(**kw)


def abstain_text(lang: str, missing: list[str], lead: str | None = None) -> str:
    lead = lead or T["no_info"][lang]
    if not missing:
        return lead
    return f"{lead} " + T["missing"][lang].format(items="; ".join(missing_label(m, lang) for m in missing))
