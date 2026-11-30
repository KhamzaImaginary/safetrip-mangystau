"""Trilingual sentence templates for assess summaries.

Every number in these sentences comes from the engine's evidence; nothing is
generated. Kazakh (and some English) wording was drafted without native-speaker
review: see README "Language review".
"""
from __future__ import annotations

from .fmt import hhmm, num_text, parse_dt

LANGS = ("ru", "kk", "en")


def _n(x, lang, places=1):
    return num_text(x, lang, places)


def factor_sentence(f: dict, lang: str, places: dict | None = None) -> str:
    code, ev, ctx, seg, day = f["code"], f["evidence"], f.get("_ctx", {}), f["segment"], f["day"]
    if code == "fuel_gap":
        dist, rng = _n(ev["distance_km"], lang), _n(ev["available_range_km"], lang)
        if ctx.get("starts_at_trip_start") and ctx.get("ends_at_finish"):
            return {"ru": f"На старте доступно {rng} км хода. До конца маршрута {dist} км без заправки.",
                    "kk": f"Жолға шыққанда {rng} км жүріс қоры бар. Маршрут соңына дейін жанармай құйылмайтын {dist} км.",
                    "en": f"The {dist} km route exceeds 80% of the available {rng} km range."}[lang]
        return {"ru": f"Участок {seg}: {dist} км без заправки при запасе хода {rng} км.",
                "kk": f"{seg} учаскесі: жүріс қоры {rng} км болғанда жанармай құйылмайтын {dist} км.",
                "en": f"Section {seg}: {dist} km without refuelling exceeds 80% of the available {rng} km range."}[lang]
    if code == "no_coverage_long":
        d, m = _n(ev["distance_km"], lang), ev["drive_min"]
        return {"ru": f"Участок {seg}: {d} км ({m} мин) без мобильной связи.",
                "kk": f"{seg} учаскесі: ұялы байланыссыз {d} км ({m} мин).",
                "en": f"Section {seg}: {d} km ({m} min) without mobile signal."}[lang]
    if code == "sor_wet":
        mm = _n(ev["rain_72h_mm"], lang)
        return {"ru": f"Ребро {seg} (день {day}) идёт по сору, осадки за 72 ч — {mm} мм (порог 5 мм).",
                "kk": f"{seg} жолы ({day}-күн) сор арқылы өтеді, 72 сағаттағы жауын-шашын — {mm} мм (шегі 5 мм).",
                "en": f"Edge {seg} (day {day}) crosses a salt flat after {mm} mm of rain in 72 h (threshold 5 mm)."}[lang]
    if code == "after_sunset":
        arr, sun = hhmm(parse_dt(ev["arrival_at"])), hhmm(parse_dt(ev["sunset_at"]))
        return {"ru": f"Прибытие в {seg} в {arr}, после заката ({sun}).",
                "kk": f"{seg} нүктесіне {arr}-де жетесіз, күн батқаннан кейін ({sun}).",
                "en": f"Arrival at {seg} at {arr}, after sunset ({sun})."}[lang]
    if code == "heat_water":
        t, w = _n(ev["temp_c"], lang), _n(ev["water_l_per_person_day"], lang)
        return {"ru": f"Жара {t} °C, воды {w} л на человека в сутки (нужно не меньше 5 л).",
                "kk": f"Ыстық {t} °C, адам басына тәулігіне {w} л су (кемінде 5 л керек).",
                "en": f"Heat of {t} °C with {w} L of water per person per day (at least 5 L needed)."}[lang]
    if code == "single_vehicle_offroad":
        return {"ru": f"Одна машина на бездорожье без связи (ребро {seg}).",
                "kk": f"Байланыссыз жолсыз жерде бір ғана көлік ({seg} жолы).",
                "en": f"A single vehicle on an off-road edge without signal ({seg})."}[lang]
    if code == "vehicle_mismatch":
        return {"ru": f"Ребро {seg} требует полного привода, у машины {ev['drive']}.",
                "kk": f"{seg} жолына толық жетек қажет, көлікте {ev['drive']}.",
                "en": f"Edge {seg} requires 4WD; the vehicle is {ev['drive']}."}[lang]
    if code == "long_drive":
        return {"ru": f"День {day}: {ev['drive_min']} мин за рулём (порог 480).",
                "kk": f"{day}-күн: рульде {ev['drive_min']} мин (шегі 480).",
                "en": f"Day {day}: {ev['drive_min']} min of driving (threshold 480)."}[lang]
    if code == "wind_dust":
        g = _n(ev["gust_m_s"], lang)
        return {"ru": f"Порывы ветра {g} м/с на открытом ребре {seg} (порог 15 м/с).",
                "kk": f"{seg} ашық жолында жел екпіні {g} м/с (шегі 15 м/с).",
                "en": f"Wind gusts of {g} m/s on open edge {seg} (threshold 15 m/s)."}[lang]
    if code == "cliff_camp":
        d = _n(ev["cliff_distance_m"], lang)
        return {"ru": f"Стоянка {seg} в {d} м от обрыва (нужно не меньше 30 м).",
                "kk": f"{seg} тұрағы жардан {d} м қашықтықта (кемінде 30 м керек).",
                "en": f"Camp {seg} is {d} m from a cliff edge (at least 30 m needed)."}[lang]
    if code == "permit_required":
        return {"ru": f"Маршрут входит в зону {seg}, для неё нужен пропуск.",
                "kk": f"Маршрут {seg} аймағына кіреді, оған рұқсат қажет.",
                "en": f"The route enters zone {seg}, which requires a permit."}[lang]
    if code == "sacred_site_rules":
        name = (ctx.get("names") or {}).get(lang) or ev.get("place", seg)
        base = {"ru": f"В маршруте сакральное место {name}.",
                "kk": f"Маршрутта киелі орын бар: {name}.",
                "en": f"The route includes the sacred site {name}."}[lang]
        rules = (ctx.get("rules") or {}).get(lang)
        if rules:
            return f"{base} {rules}"
        missing = {"ru": "Правил посещения в базе нет.", "kk": "Бару ережелері базада жоқ.",
                   "en": "The database has no visiting rules for it."}[lang]
        return f"{base} {missing}"
    raise KeyError(code)


GREEN = {"ru": "Факторов риска не выявлено.", "kk": "Қауіп факторлары анықталмады.",
         "en": "No risk factors found."}


def insufficient(missing: list[str]) -> dict[str, str]:
    items = "; ".join(missing)
    return {"summary_ru": f"Недостаточно данных для оценки. Не хватает: {items}.",
            "summary_kk": f"Бағалау үшін деректер жеткіліксіз. Жетіспейді: {items}.",
            "summary_en": f"Not enough data to assess this trip. Missing: {items}."}


DISCLAIMER = {
    "ru": "Оценка основана на собранных данных; фактическая обстановка на маршруте может измениться.",
    "kk": "Бағалау жиналған деректерге негізделген; маршруттағы нақты жағдай өзгеруі мүмкін.",
    "en": "This assessment is based on collected data; actual conditions on the route may have changed.",
}
