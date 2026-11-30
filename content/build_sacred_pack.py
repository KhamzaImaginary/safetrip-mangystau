"""Builds content/sacred_rules.json - the downloadable sacred-site etiquette pack.

Researched on 2026-11-29 from the web sources listed below (paraphrased, not quoted).
Kazakh and some English wording were written without native-speaker review.
Run: python content/build_sacred_pack.py
"""
import json
from pathlib import Path

DATE = "2026-11-29"
SOURCES = {
    "lp_beket": ("Lonely Planet - Beket-Ata", "https://www.lonelyplanet.com/pois/1578985"),
    "welcome_beket": ("Welcome.kz - Beket Ata Underground Mosque",
                      "https://welcome.kz/en/info-cities/mangystau/beket-ata-underground-mosque"),
    "eurasia_beket": ("Eurasia.Travel - Underground Mosque of Beket-Ata",
                      "https://eurasia.travel/kazakhstan/mangystau/beket-ata-mosque/"),
    "eurasia_shakpak": ("Eurasia.Travel - Shakpak-Ata Underground Mosque", "https://eurasia.travel/?p=25176"),
    "eurasia_shopan": ("Eurasia.Travel - Shopan-Ata: historical data",
                       "https://eurasia.travel/kazakhstan/mangystau/shopan-ata-mosque/historical-data/"),
    "kt_beket": ("Kazakhstan.travel - Beket Ata Underground Mosque",
                 "https://kazakhstan.travel/tourist-spot/en/121/beket-ata-underground-mosque"),
    "kt_shopan": ("Kazakhstan.travel - Shopan Ata Underground Mosque",
                  "https://kazakhstan.travel/tourist-spot/en/117/podzemnaya-mechet-shopan-ata"),
    "orexca_karaman": ("Orexca - Karaman-ata", "https://orexca.com/kazakhstan/mangystau/karaman-ata.htm"),
    "orexca_beket": ("Orexca - Beket-ata", "https://orexca.com/kazakhstan/mangystau/beket-ata.htm"),
    "eurasia_karaman": ("Eurasia.Travel - Karaman-Ata and Beky", "https://eurasia.travel/kazakhstan/mangystau/karaman-ata/"),
    "qazaqculture": ("QazaqCulture - Beket Ata", "https://qazaqculture.com/heritage/kulturnoe-nasledie/podzemnaya-mechet-beket-ata"),
    "livetheworld": ("Live the World - Beket-Ata",
                     "https://livetheworld.com/post/find-peace-in-beket-ata-the-underground-mosque-of-mangystau-z4jr"),
    "dangerousroads": ("DangerousRoads - Beket Ata", "https://www.dangerousroads.org/asia/kazakhstan/underground-mosque-of-sacred-beket-ata"),
    "tengri": ("Tengrinews - necropolises of Mangystau",
               "https://tengrinews.kz/my-country/zdes-obretayut-nadejdu-kakie-zagadki-skryivayut-nekropoli-449679/"),
    "aviasales_kk": ("Aviasales.kz - Mangystau (kk)", "https://www.aviasales.kz/demalys/kk/article/zherdegi-mars-manystauda"),
    "unesco": ("UNESCO WHC nomination document (coordinates)", "https://whc.unesco.org/document/219563"),
    "lp_sultan": ("Lonely Planet - Sultan Epe", "https://www.lonelyplanet.com/kazakhstan/attractions/sultan-epe/a/poi-sig/1550697/356857"),
}

GENERAL = [
    {"id": "dress", "sources": ["lp_beket", "eurasia_shakpak", "eurasia_shopan", "aviasales_kk"],
     "ru": "Одежда скромная: длинные рукава и брюки или длинная юбка, без шорт и открытых плеч; женщинам - платок на голову.",
     "kk": "Киім ұстамды болсын: ұзын жең, шалбар не ұзын юбка, шорт пен ашық иық болмасын; әйелдер орамал тартады.",
     "en": "Dress modestly: long sleeves and trousers or a long skirt, no shorts or bare shoulders; women cover their hair with a scarf."},
    {"id": "quiet", "sources": ["lp_beket", "eurasia_shakpak"],
     "ru": "Внутри соблюдайте тишину; если паломники молятся - сядьте и подождите спокойно.",
     "kk": "Ішінде тыныштық сақтаңыз; зияратшылар намаз оқып жатса, тыныш отырып күтіңіз.",
     "en": "Keep silent inside; if pilgrims are praying, sit and wait quietly."},
    {"id": "shoes", "sources": ["orexca_karaman"],
     "ru": "Где пол застелен коврами, разуйтесь перед входом в подземную мечеть.",
     "kk": "Еден кілеммен төселген жерде жерасты мешітіне кірер алдында аяқ киімді шешіңіз.",
     "en": "Where the floor is carpeted, take your shoes off before entering the underground mosque."},
    {"id": "photo", "sources": ["eurasia_shopan", "qazaqculture"],
     "ru": "Снимать снаружи обычно можно, внутри подземных мечетей - как правило нельзя. Спросите смотрителя: он рассказывает правила на месте.",
     "kk": "Сыртта суретке түсіруге болады, жерасты мешітінің ішінде әдетте болмайды. Шырақшыдан сұраңыз: ол орнында ережені түсіндіреді.",
     "en": "Photos outside are usually fine; inside the underground mosques they are usually not allowed. Ask the caretaker, who explains the rules on site."},
    {"id": "food", "sources": ["lp_beket", "welcome_beket", "eurasia_beket"],
     "ru": "Принято привозить еду, чтобы разделить с паломниками: баурсаки, лепёшки, чай, сахар, сладости.",
     "kk": "Зияратшылармен бөлісу үшін тағам ала келу дәстүрі бар: бауырсақ, нан, шай, қант, тәтті.",
     "en": "It is customary to bring food to share with other pilgrims: baursaks, flatbread, tea, sugar, sweets."},
    {"id": "order", "sources": ["kt_beket", "kt_shopan", "welcome_beket", "aviasales_kk"],
     "ru": "По традиции паломники сначала заезжают в Шопан-Ата и только потом едут в Бекет-Ата.",
     "kk": "Дәстүр бойынша зияратшылар алдымен Шопан атаға соғып, содан кейін Бекет атаға барады.",
     "en": "By tradition, pilgrims stop at Shopan-Ata first and only then continue to Beket-Ata."},
    {"id": "donation", "sources": ["livetheworld"],
     "ru": "За местами ухаживают местные жители; посетители обычно оставляют пожертвование на содержание.",
     "kk": "Бұл орындарды жергілікті тұрғындар күтеді; келушілер әдетте ұстауға қайырымдылық қалдырады.",
     "en": "Local people look after these sites; visitors usually leave a donation for their upkeep."},
    {"id": "protected", "sources": ["tengri"],
     "ru": "Некрополи и подземные мечети - охраняемые государством памятники (Мангистауский историко-культурный заповедник с 1980 года): ничего не трогайте, не забирайтесь на надгробия и не уносите камни.",
     "kk": "Некрополдер мен жерасты мешіттері - мемлекет қорғауындағы ескерткіштер (1980 жылдан Маңғыстау тарихи-мәдени қорығы): ештеңеге тимеңіз, құлпытастарға шықпаңыз, тас алып кетпеңіз.",
     "en": "Necropolises and underground mosques are state-protected monuments (Mangystau historical and cultural reserve since 1980): touch nothing, do not climb the gravestones and do not take stones away."},
]

SITES = [
    {"id": "sacred:beket-ata", "coords": [54.0702, 43.5971],  # from OpenStreetMap (ODbL)
     "names": {"ru": ["Бекет-Ата", "Бекет ата", "мечеть Бекет-Ата", "Огланды"], "kk": ["Бекет ата", "Бекет-Ата", "Оғыланды"],
               "en": ["Beket-Ata", "Beket Ata", "Oglandy"]},
     "rules": {"ru": "Спуск к мечети - утром (для тех, кто ночевал) или после 14:00. Одна из комнат (захоронение сестры Бекет-Ата, Акуаш) - только для женщин. В гостевом доме отдельные комнаты для мужчин и женщин.",
               "kk": "Мешітке түсу - таңертең (түнеп қалғандар үшін) немесе 14:00-ден кейін. Бір бөлмеге (Бекет атаның қарындасы Ақуаштың жерленген жері) тек әйелдер кіреді. Қонақ үйде ерлер мен әйелдерге бөлек бөлмелер бар.",
               "en": "The descent to the mosque is in the morning (for those who stayed overnight) or after about 2 pm. One room (the tomb of Beket-Ata's sister Akkuash) is for women only. The guest house has separate rooms for men and women."},
     "sources": ["lp_beket", "dangerousroads", "orexca_beket"]},
    {"id": "sacred:shopan-ata", "coords": [53.3933, 43.5472],
     "names": {"ru": ["Шопан-Ата", "Шопан ата"], "kk": ["Шопан ата", "Шопан-Ата"], "en": ["Shopan-Ata", "Shopan Ata"]},
     "rules": {"ru": "По традиции её посещают перед Бекет-Ата. Внутри подземной мечети снимать, как правило, нельзя. Для прогулки по некрополю нужна удобная обувь.",
               "kk": "Дәстүр бойынша Бекет атаға дейін зиярат етіледі. Жерасты мешітінің ішінде әдетте суретке түсіруге болмайды. Некрополды аралау үшін ыңғайлы аяқ киім керек.",
               "en": "By tradition it is visited before Beket-Ata. Photography inside the underground mosque is usually not allowed. Wear comfortable shoes for the necropolis."},
     "sources": ["kt_shopan", "eurasia_shopan"]},
    {"id": "sacred:shakpak-ata", "coords": [51.1334, 44.4414],
     "names": {"ru": ["Шакпак-Ата", "Шакпак ата"], "kk": ["Шақпақ ата", "Шакпак-Ата"], "en": ["Shakpak-Ata", "Shakpak Ata"]},
     "rules": {"ru": "Внутри просят тишины, особенно при паломниках. Без коротких юбок, шорт, обтягивающей одежды и открытых плеч.",
               "kk": "Ішінде, әсіресе зияратшылар болғанда, тыныштық сақталады. Қысқа юбка, шорт, тар киім және ашық иық болмасын.",
               "en": "Silence is asked for inside, especially when pilgrims are present. No short skirts, shorts, tight clothes or bare shoulders."},
     "sources": ["eurasia_shakpak"]},
    {"id": "sacred:karaman-ata", "coords": [51.8719, 43.8997],
     "names": {"ru": ["Караман-Ата", "Караман ата"], "kk": ["Қараман ата", "Караман-Ата"], "en": ["Karaman-Ata", "Karaman Ata"]},
     "rules": {"ru": "Пол застелен коврами - разуйтесь перед спуском в мечеть. Для паломников есть дом для ночёвки.",
               "kk": "Еденге кілем төселген - мешітке түсер алдында аяқ киімді шешіңіз. Зияратшыларға түнейтін үй бар.",
               "en": "The floor is carpeted, so take your shoes off before going down into the mosque. There is a house for pilgrims to stay overnight."},
     "sources": ["orexca_karaman", "eurasia_karaman"]},
    {"id": "sacred:sultan-epe", "coords": [51.0128, 44.1380],
     "names": {"ru": ["Султан-Эпе", "Султан эпе"], "kk": ["Сұлтан үпі", "Сұлтан-Епе", "Султан-Эпе"], "en": ["Sultan-Epe", "Sultan Epe"]},
     "rules": {"ru": "Комплекс на краю глубокого каньона: некрополь, подземная мечеть и колодец, связанный со святым источником. Держитесь подальше от края обрыва; качество воды в колодце не проверено.",
               "kk": "Кешен терең шатқалдың жиегінде: некрополь, жерасты мешіті және қасиетті бұлақпен байланысты құдық. Жар жиегінен алыс жүріңіз; құдық суының сапасы тексерілмеген.",
               "en": "The complex sits on the edge of a deep canyon: necropolis, underground mosque and a well linked to a holy spring. Keep away from the cliff edge; the well water has not been tested."},
     "sources": ["lp_sultan"]},
]


def main():
    general = {lang: " ".join(r[lang] for r in GENERAL) for lang in ("ru", "kk", "en")}
    places = []
    for s in SITES:
        rules = {lang: s["rules"][lang] + " " + general[lang] for lang in ("ru", "kk", "en")}
        rec = {"id": s["id"], "names": s["names"], "type": "sacred", "synthetic": False,
               "source": "; ".join(SOURCES[k][1] for k in s["sources"] + ["lp_beket", "tengri"]),
               "source_date": DATE, "native_review": "pending",
               "fields": {"rules": rules,
                          "description": {"ru": f"Сакральное место Мангистау. {s['rules']['ru']}",
                                          "kk": f"Маңғыстаудың киелі орны. {s['rules']['kk']}",
                                          "en": f"Sacred site of Mangystau. {s['rules']['en']}"}}}
        if s["coords"]:
            rec["coordinates"] = s["coords"]
        places.append(rec)
    pack = {"pack": "sacred_rules", "version": 1, "source_date": DATE,
            "note": {"ru": "Правила собраны из открытых источников; на месте слушайте смотрителя.",
                     "kk": "Ережелер ашық дереккөздерден жиналды; орнында шырақшыны тыңдаңыз.",
                     "en": "Rules gathered from public sources; on site, follow the caretaker."},
            "general": GENERAL, "places": places,
            "sources": [{"id": k, "title": t, "url": u} for k, (t, u) in SOURCES.items()]}
    out = Path(__file__).with_name("sacred_rules.json")
    out.write_text(json.dumps(pack, ensure_ascii=False, indent=1), encoding="utf-8")
    print(out, len(places), "sites,", len(GENERAL), "general rules")


if __name__ == "__main__":
    main()
