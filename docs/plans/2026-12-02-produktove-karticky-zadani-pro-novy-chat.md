# Zadání pro nový chat: produktové kartičky a ilustrace v POS

Toto je předání implementace, nikoli doplnění pravidel v AGENTS.md.
Plánovací PR obsahuje pouze dokumentaci. Následující text lze vložit do nového
chatu nad repozitářem michalhorcic/cozy-checkout.

## Text k vložení do nového chatu

Implementuj produktové kartičky a společné ilustrace v POS podle plánu
[Produktové kartičky a společné ilustrace v POS](2026-12-02-produktove-karticky-a-ilustrace-pos.md)
v souboru `docs/plans/2026-12-02-produktove-karticky-a-ilustrace-pos.md`.

Nejprve přečti AGENTS.md, stáhni aktuální origin/main a porovnej skutečný stav
s plánem. Pokud plánovací PR ještě není sloučený, přečti plán z jeho větve
`docs/product-cards-plan-2026-12-02`; implementační větev založ z aktuálního main
a potřebný plán přenes. Pokud je PR již sloučený, pokračuj přímo ze současného main.
Případné rozdíly podkladů zaznamenej do průběhu plánu.

Potvrzené produktové zadání znovu nevyjasňuj:

- Kartička má hostovi pomoci vybrat správnou položku v tabletu,
  například nezaměnit nealkoholické pivo za limonádu.
- Produkty jsou libovolné a dynamické; žádný pevný seznam typů a žádné
  přejmenování katalogu nebo změna účetního zařazení.
- Stejná jednoduchá ilustrace je na kartičce i u produktu v POS,
  v kategoriích i rychlých volbách.
- Rozměr kartičky 100 × 140 mm, krémový/zelený styl Jindřichova domu,
  pouze čeština, obrázek a přesný aktuální název, bez ceny.
- U produktu bude samostatný volný popis pro generování obrázku.
- Obrázek generuje OpenAI na explicitní žádost a uloží se trvale.
  Otevření POS, náhled, změna názvu/popisu ani tisk AI nevolají.
- Hromadná akce generuje pouze chybějící obrázky vybraných produktů.
  Hotové obrázky se mění jen ruční regenerací nebo vlastním uploadem.
- Správce má jednotlivý SVG/PDF a hromadný PDF tisk na A4 se zachováním
  fyzického rozměru; stejný produkt sdílí obrázek napříč velikostmi porcí.

Postupuj podle checklistu a podmínek dokončení v plánu. Začni doménovým modelem
a uloženými médii, potom klientem a Oban úlohami, administrací, zobrazením
v POS a tiskem. Použij stávající Req, Oban, PostgreSQL, PIN a vhodnou PDF
infrastrukturu; nevytvářej novou službu bez potřeby. Přesné modely a API ověř
v aktuálních oficiálních podkladech, závislosti přes Context7 dle AGENTS.md.

Ochranu před duplicitním zpoplatněním řeš už v první verzi: atomické zařazení,
jeden aktivní požadavek na produkt, trvalá rezervace před odesláním, žádný
automatický nový POST při nejasném výsledku, ochrana před starým workerem.
Při neúspěšné regeneraci ponech původní obrázek. Upload a tisk fungují i bez AI.

Vyřeš hromadné načítání metadat bez N+1 a bez originálních bytes v běžném seznamu.
AGENTS.md říká: „V příštích pracích si hlídej N+1 problém. Vždy na něj upozorni
a nech si schválit efektivnější řešení.“ Před implementací tohoto bodu vyhodnoť
aktuální zadání a případný již udělený souhlas. Pokud souhlas stále chybí,
polož jen cílenou otázku k hromadnému načítání podle této konkrétní instrukce;
mezitím pokračuj na nezávislých částech. Tento plán nesmíš vydávat za záznam
výslovného technického schválení.

Doplň testy chování a chyb přes Req.Test bez placených AI volání.
Lokální testy standardně nespouštěj, nečekej na CI a nepolluj je podle AGENTS.md;
CI ověří uživatel. Pro změněný Elixir/HEEx spusť předepsaný formatter a před
commitem projektovou kontrolu formátování s připnutým toolchainem.
Omezení ověření uveď pravdivě.

Aktualizuj plán a POS_SYSTEM.md podle skutečně dodané funkce. Vytvoř
implementační větev, commity a PR s migracemi, konfigurací a ověřením.
Připoj PR k novému chatu. Bez dalšího zadání nenasazuj a nevolej skutečné
placené generování jako součást automatických kontrol.

## Podklady a hranice předání

Plán vznikl nad main `015d021ff9dff55145a3e79bb2cdc179cd2eba07`.
Původní [SVG cenovky na Disku](https://drive.google.com/drive/folders/18NkEGWGqZz4FvfL_VWnuUBbGpyXiW2JM)
jsou vizuální reference, nikoli současný katalog/ceník.
Stav produkčního katalogu, přístup k obrazovému modelu a fyzický tisk se
v plánovacím chatu neověřovaly. Po implementaci nabídni pilot na třech různých
aktuálních produktech a kontrolu na tabletu i papíře.
