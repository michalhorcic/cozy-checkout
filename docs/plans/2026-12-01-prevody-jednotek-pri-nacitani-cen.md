# Převody kusů, hmotnosti a objemu při načítání cen surovin

- Stav: implementováno; čeká na ověření CI uživatelem a provozní kontrolu
- Vytvořeno: 2026-12-01
- Aktualizováno: 2026-12-01
- Podklady: aktuální `origin/main`, commit `9d871a0`, a rozhodnutí uživatele v tomto chatu.
- Související návod: [Nákupy a kalkulované náklady surovin](../features/CATERING.md#nákupy-a-kalkulované-náklady-surovin).
- Plánovací PR #168 byl sloučen do `origin/main` (`e8ae61b`). Implementace vychází z tohoto main; přidává migraci, UI, AI kontrakt a regresní testy.

## Problém a očekávaný výsledek

Doklad uvádí 4 ks cibule, ale katalog vede surovinu v kg. Obsluha dostane
vysvětlený návrh převodu, upraví jej nebo odmítne a teprve po schválení uloží
cenu za základní jednotku. Totéž platí pro ml/l ↔ g/kg a g/kg ↔ ks.

Jde o příjem cen do nákladovosti kuchyně. Tento tok dnes nenaskladňuje zboží;
ani nová funkce nezakládá skladové nebo účetní doklady. Katalog nadále používá
kg/l/ks; g/ml jsou vstupní a zobrazovací jednotky.

## Současný stav a podklady

| Oblast | Ověřený stav a místo změny |
| --- | --- |
| AI | `lib/cozy_checkout/kitchen_costs/price_extractor.ex`: Responses API, strict schema v1, prompt verze 2. Výslovně zakazuje odhad hustoty a hmotnosti kusu. |
| Koncept | `PriceImport` uchovává originál, proposal, draft a metadata. `PriceImports.clean_draft/2` propouští jen vyjmenovaná pole. Oban workery a `PriceImports` již mají retry, run ID, revizi a ochranu před opožděným výsledkem. |
| Potvrzení | `PriceImports.confirm/4` validuje vybrané řádky v transakci, zamyká suroviny hromadně. `observation!/2` používá `PurchaseLine.changeset/2` a odmítá neslučitelné jednotky. |
| Balení | quantity znamená celkové množství. `PurchaseLine.validate_packaging/1` ověřuje součin balení ve stejné dimenzi; nepodporuje „quantity = 4 ks, balení = 4 × 250 g“. |
| Katalog | `Recipes.Ingredient` má base_unit a package_size, ale žádnou hustotu ani hmotnost kusu. package_size je nákupní zaokrouhlení v základní jednotce, nikoli důkaz obsahu konkrétního výrobku. |
| Převody | `Recipes.compatible?/2` a `to_base/3` podporují g→kg, ml→l a identické základní jednotky. Používají je i recepty a mrazák. |
| Slovník | `KitchenCosts.Mapping` mapuje obchod + normalizovaný nákupní název na surovinu, má lock_version a archived_at; zápis je opt-in. EAN ani identifikátor varianty výrobku dnes není. |
| Ceny | `PriceObservation` uchovává vstupní quantity/unit/line_total i base_quantity/base_unit. `PriceSource` čte SQL view `kitchen_effective_prices`; `Prices` a `PriceTrend` počítají z base_quantity. |
| UI | `lib/cozy_checkout_web/live/kitchen_costs_live/index.ex` a `index.html.heex`: `/admin/kitchen-costs/imports/:id`; `calculated_price/2` používá jen `Recipes.to_base/3`. Historie je také v `KitchenCostsLive.Prices`. |
| Kompatibilita | Migrace `20261130130000_add_kitchen_price_imports.exs` sjednocuje nové ceny a staré nákupy ve view. Starý `Import` a JSON v `priv/kitchen_costs` jsou jen kompatibilní starší cesta. |

Relevantní testy jsou v `test/cozy_checkout/` a `test/cozy_checkout_web/`:
`kitchen_price_imports_test.exs`, `kitchen_price_extractor_test.exs`,
`kitchen_price_import_concurrency_test.exs`, `kitchen_price_sources_test.exs`,
`kitchen_costs_live_test.exs`, `kitchen_cost_prices_live_test.exs` a testy reportů.

## Rozhodnutí a rozsah

| Datum | Rozhodnutí | Potvrzení / zdroj |
| --- | --- | --- |
| 2026-12-01 | Už první verze nabízí AI odhad hmotnosti kusu nebo hustoty, s vysvětlením a výslovným schválením. | Výslovná odpověď uživatele. |
| 2026-12-01 | Zapamatování je samostatná volba; příště se převod znovu nabídne ke kontrole. | Výslovná odpověď uživatele. |
| 2026-12-01 | Suroviny a pravidla se načtou hromadně pro doklad, bez N+1 dotazů podle řádků. | Výslovné schválení uživatele podle AGENTS.md. |
| 2026-12-01 | Implementace bude předána do jiného chatu, tento PR dodává plán. | Zadání uživatele. |

Technický návrh níže doplňuje tato rozhodnutí. Zachovává administrátorský PIN,
cenovou politiku, vážené ceny, slevy a historii. Nepřidává internetovou databázi
hustot, EAN, sklad, účetnictví ani obecné převody receptur. ks ↔ objem a automatické
řetězení více odhadů nejsou součástí první verze.

## Navržené řešení

### Výpočet a výběr návrhu

Přidat například čistý modul `KitchenCosts.UnitConversion`, společný pro náhled
i serverové potvrzení. Neměnit globální význam `Recipes.compatible?/2`:
ml a kg se nestávají obecně slučitelnými jednotkami.

- kg/g a l/ml zůstávají přesné a automatické jako dnes.
- ks ↔ hmotnost potřebuje hmotnost jednoho kusu; objem ↔ hmotnost potřebuje
  hustotu s viditelnou jednotkou (např. g/ml = kg/l).
- U kusu rozlišit kus suroviny a kus balení. Doložený obsah konkrétního balení
  je přesný převod, samotné slovo ks nezaručuje stejný výrobek.
- Uživatel může zadat skutečnou celkovou hmotnost/objem místo faktoru.
  Tento jednorázový přepočet se standardně nenabízí k zapamatování jako stabilní
  pravidlo pro různě velké kusy.
- Pořadí návrhů: doložený obsah balení → potvrzené pravidlo se shodným kontextem
  → AI odhad. Rozpor mezi dokladem a pravidlem zobrazit; nepřepsat jej tiše.
  Ruční zadání má přednost.
- AI nemusí najít vhodný odhad: null + vysvětlení vede k ručnímu doplnění,
  nikdy k implicitní hustotě vody nebo výchozí hmotnosti kusu.
- Všechny nově zavedené převody mezi dimenzemi výslovně potvrdit, i pokud
  vycházejí z balení. Pouhé vybrání řádku pro uložení nestačí.

Výpočty používají `Decimal`, bez floatů; částka řádku s DPH se nemění.
Normalizovat na kg, l a faktor kg/ks nebo kg/l:

| Vstup → katalog | Výpočet base_quantity | Příklad a výsledná cena |
| --- | --- | --- |
| ks → kg | ks × kg/ks | 4 × 0,15 = 0,6 kg; 32 Kč / 0,6 kg ≈ 53,33 Kč/kg |
| kg/g → ks | kg ÷ kg/ks | 1 kg / 0,25 = 4 ks; 120 Kč / 4 = 30 Kč/ks |
| ml/l → kg | l × kg/l | 1 000 ml × 0,92 = 0,92 kg; 92 Kč / 0,92 = 100 Kč/kg |
| kg/g → l | kg ÷ kg/l | 920 g / 0,92 = 1 l; 92 Kč / 1 = 92 Kč/l |
| kus balení → kg | počet × doložený obsah | 4 × 250 g = 1 kg; 120 Kč / 1 = 120 Kč/kg |

Zlomkové kusy nezakulacovat na celé: zkreslilo by to cenu. Zobrazit, že jde
o přepočtené množství. Odmítnout nulu, záporné/neplatné faktory, nepodporované
dimenze a hodnoty mimo DB rozsah. base_quantity ukládat jednotně na scale 12,
ověřit kladnost i po kvantizaci. Cenu počítat ze stejného uloženého množství;
peníze zaokrouhlovat až při zobrazení.

### Koncept a hranice potvrzení

Na každém řádku oddělit vstup z dokladu, návrh převodu a jeho potvrzení.
Zachovat původní AI proposal i soubor. Převod nepřepisuje quantity/unit na hmotnost,
ale vypočítá base_quantity/base_unit. Ruční oprava dokladu není přepis originálu.

Návrh obsahuje typ, faktor a jednotku nebo ruční cílové množství, původ
(`document`, `remembered`, `ai_estimate`, `manual`), vysvětlení, doložení/odhad
a případné rule ID/verzi. Zapamatovaný AI odhad musí nadále nést příznak odhadu.
U ručního zadání rozlišit zváženou hodnotu a pracovní odhad.

Schválení vytvoří server při samostatné události **Potvrdit převod** a naváže
je na stabilní ID řádku a otisk všech relevantních vstupů: surovina, quantity/unit,
balení, faktor/cílové množství, cílová jednotka, původ a verze návrhu.
Hidden field ani pole z AI nejsou důkaz souhlasu. `clean_draft/2` zachová
serverová pole jen z předchozího konceptu. Změna vstupů zruší potvrzení;
změna obchodu nebo nákupního názvu také zruší vazbu na pravidlo. Nepřiřazovat
souhlas podle indexu: přesun či odebrání řádku jej nesmí přenést jinam.

V `confirm/4` znovu ověřit otisk, aktivní surovinu, jednotky a verzi pravidla
a přepočítat množství. Jeden vybraný řádek s neschváleným převodem zruší celou
transakci s chybou u řádku. Nevybrané nevyřešené řádky neblokují uložení.
Zachovat revize, idempotenci, náhrady a logiku duplicit.

### Datový model a zapamatovaná pravidla

Navrhovaná aditivní migrace:

- Nullable JSONB `conversion` u `kitchen_price_observations`: neměnný snapshot
  typu, faktoru, jednotek, původu, vysvětlení, odhadového charakteru, rule ID/verze
  a času schválení. Čísla serializovat jako desetinné řetězce.
  `base_quantity/base_unit` nadále slouží výpočtům, snapshot auditu.
- Tabulka `kitchen_unit_conversion_rules`: UUID, obchod, normalizovaný nákupní
  název, ingredient_id, zdrojová/cílová základní jednotka, typ a faktor, kontext
  balení, původ/vysvětlení a příznak odhadu, lock_version, archived_at, timestamps.
  Pozitivní faktor a povolené kombinace omezit také DB constraints.
  Unikátní aktivní klíč zahrne obchod, název, surovinu, směr a podpis balení;
  chybějící balení má explicitní podpis, aby NULL neobcházel unikátnost.
- Rozšířit `kitchen_effective_prices` o snapshot pro historii; ve větvi starých
  nákupů použít typované NULL. Doplnit pole do `PriceSource`. Migrace view má
  zpětný SQL krok se současnou podobou view.

Slovník přiřazení a převodová pravidla jsou dvě nezávislé volby. Převod se
zapamatuje jen s aktivním opt-in v transakci potvrzení cen. Aktualizaci chrání
očekávaná verze a konzistentní pořadí zámků; konflikt vrátí koncept ke kontrole.
Rozporné zápisy stejného klíče z více řádků dokladu odmítnout. Změna nebo archivace
pravidla nikdy nepřepočítá minulou cenu.

Pravidlo pro ml/l sdílí normalizovanou dimenzi; obdobně g/kg. Neshoda balení
nebo suroviny vyloučí automatický návrh pravidla. Shodný název může skrývat změnu
gramáže, proto se i shodné pravidlo vždy kontroluje. U dalšího návrhu umožnit
pravidlo nahradit nebo přestat nabízet (archivovat), bez rozsáhlé nové správy.

Stará data dostanou conversion = NULL bez přepočtu. Rozpracované koncepty bez
nových polí zůstanou čitelné. `replace/3` kopíruje snapshot do návrhu nové verze,
ale vyžaduje nové potvrzení převodu; totéž při opakovaném AI čtení.
Starý JSON kontrakt a globální validační chování `PurchaseLine` zachovat.
Nový tok dostane vlastní validaci vstupů/balení nebo společný čistý validátor,
aby 4 ks × 250 g prošly pouze s doloženým a potvrzeným převodem.

### AI a provoz

Rozšířit existující `PriceExtractor`, strict schéma a validaci o oddělený návrh
převodu. Zvednout schema/prompt verzi a ošetřit staré uložené návrhy i běhy
zahájené před nasazením. Faktické údaje dokladu nesmí AI nahradit odhadnutými.
Původ `document` vyžaduje konkrétní čitelný údaj a umístění; vysvětlení AI není
ověřený externí zdroj. Bez doložení jde o `ai_estimate`.

Návrh tvořit v rámci současného čtení, bez dalšího volání při každé editaci.
Aplikace ověří typ, jednotky, rozsah a potřebnost převodu. AI nikdy nenastavuje
souhlas; návrhy mezi dimenzemi nepředvybírat k uložení. Chybný návrh převodu
nesmí ztratit čitelné řádky a možnost ruční úpravy. Nenabízet falešně přesná
procenta jistoty.

Použít stávající OpenAI konfiguraci, Oban, limity, retry řízené workerem,
metadata modelu/promptu a ochranu run/revision. Ruční převod a pravidla fungují
i s vypnutou AI. Při ručním přiřazení jiné suroviny nabídnout ruční převod
nebo nové explicitní AI čtení, nikoli skrytý placený požadavek při každém výběru.

### UI a dopad do cen

U neslučitelných jednotek rozbalit panel **Převod jednotek**: vstupní množství,
katalogová jednotka, návrh „1 ks ≈ 150 g“ / „hustota ≈ 0,92 g/ml“, původ,
vysvětlení, výsledné množství a cena za základní jednotku.
Akce: **Potvrdit převod**, **Upravit**, **Zadat skutečné množství**, **Odmítnout**.
Zapamatování má vlastní nezaškrtnutou volbu, oddělenou od zapamatování suroviny.
Odmítnutí ponechá řádek nevybraný a k ruční úpravě, nemaže doklad ani návrh.
Po schválení může obsluha řádek vybrat a uložit současným tlačítkem pro ceny.

Náhled i server používají stejný výpočet. V historii a detailu zobrazit vstup,
výsledek, faktor a označení odhadu. `Prices` a `PriceTrend` nadále váží podle
base_quantity; potvrzený odhad vstupuje do ceny jako jiný potvrzený zdroj, ale
nese označení „množství odhadnuto“. Ve vypočítaných nákladech/reportech přenést
upozornění na odhadovaný zdroj, zachovat dosavadní pravidlo úplnosti a neměnit
staré reporty. Při tvorbě nového reportu uložit tuto informaci do jeho snapshotu.

### Výkon, oprávnění a historie

Pravidla a suroviny načítat po sadách pro celý doklad, v paměti indexovat podle
klíče. Pro historii použít snapshot, nikoli aktuální pravidlo u každé ceny.
Zápisy/zámky jednotlivých pravidel jsou povolené; počet SELECTů pro lookup
nesmí růst s počtem řádků. Zachovat PIN ochranu administrace a originálů,
bez nových veřejných endpointů. Oprava ceny jde přes novou potvrzenou verzi.

## Postup realizace

- [x] Ověřit aktuální main proti plánu a případné změny zapsat do průběhu.
- [x] Implementovat čistý výpočet, normalizaci, limity a společný výsledek pro náhled/uložení.
- [x] Přidat migraci snapshotu, pravidel a view; Ecto schémata, constraints a indexy.
- [x] Zapojit životní cyklus návrhu/schválení a stabilní ID řádků do save/confirm/replace.
- [x] Doplnit hromadné načítání, opt-in zápis, archivaci a souběžné verze pravidel.
- [x] Rozšířit AI kontrakt, prompt a validaci; zachovat staré koncepty a běhy.
- [x] Doplnit panel, odmítnutí, reset schválení, cenu a historii odhadů v LiveView.
- [x] Přenést označení odhadu do zdrojů cen a nově vytvářených reportů.
- [x] Doplnit regresní testy níže a aktualizovat CATERING.md podle dodané funkce.
- [x] Otevřít implementační PR s migracemi a kontrolami; CI ověří uživatel.

## Ověření a podmínky dokončení

1. Doménové testy všech směrů a příkladů výše, přesných převodů, zlomkových kusů,
   ručního množství, neplatných faktorů, přetečení a velmi malého výsledku.
   Částka se nemění; náhled odpovídá uložené hodnotě.
2. `kitchen_price_imports_test.exs`: vstupní ks/ml se zachovají; správný snapshot
   a base_quantity; bez potvrzení nelze vybraný převod uložit. Změna vstupů,
   pořadí/ID řádku či podvržený souhlas neobejdou server. Nevybrané neplatné
   řádky neblokují; vybraný chybný řádek vrátí vše zpět.
3. Balení: 4 ks × 250 g projde novým potvrzeným tokem; nesouhlas počtu/obsahu
   se zobrazí. package_size není důkaz. Stávající 2 × 250 ml = 500 ml a staré
   nákupy se chovají stejně jako dosud.
4. Pravidla: opt-in, oddělení od slovníku, další nákup vyžaduje nové schválení;
   jiné balení/surovina/obchod nezvolí cizí pravidlo; archivace, rozpory jednoho
   dokladu a zastaralé verze vrátí kontrolovatelnou chybu.
5. `kitchen_price_import_concurrency_test.exs`: dvě DB spojení, idempotentní
   dvojklik, konkurenční změna pravidla, atomický rollback pravidel i cen.
6. `kitchen_price_extractor_test.exs` přes `Req.Test`: oddělení údajů a odhadu,
   chybějící/nesprávný odhad, neplatné faktory, AI pole souhlasu, konflikt
   dokladu/pravidla a zastaralý běh. Žádné skutečné API požadavky.
7. LiveView: panel → úprava → schválení → reload → uložení; změna zruší souhlas,
   odmítnutí řádek neuloží, historie vysvětlí cenu. PIN a ruční režim bez AI.
8. Ceny/reporty: převod vstoupí do vážené ceny podle base_quantity, propaguje
   upozornění na odhad; změna pravidla nepřepočítá historii ani uložený report.
   Náhrada zachová audit původní verze a vyžádá nové potvrzení převodu.
9. Počet lookup SELECTů pro 1 a 50 různých řádků/pravidel zůstane konstantní;
   navázat na existující test hromadného čtení v kitchen_price_imports_test.
10. Migrace nahoru/dolů v testovací DB: view se starými i novými zdroji, NULL
    u historických převodů; rozpracovaný starý koncept neztratí údaje.

Testy implementace spouští standardně GitHub CI podle AGENTS.md. Ručně ověřit
skutečnou účtenku s balením, vážený nákup, proměnlivý kus a tekutinu, mobilní
editor i zamítnutý odhad. Toto plánovací PR takové ověření neprovádí.

## Nasazení a rizika

Implementace vyžaduje aditivní migraci, aktualizaci view a AI kontraktu, nikoli
novou službu nebo povinný secret. Ošetřit rozpracované AI joby staré verze.
Žádné zpětné přepočty cen. Před rollbackem aplikace na starou verzi zastavit nové
převody: stará opravná cesta neumí kopírovat jejich snapshot. Data nemažte;
down migraci s převodovými daty neprovádět bez zálohy. Přesné převody a ruční
zadání musí zůstat dostupné při chybě AI.

Hlavní věcné riziko je proměnlivá velikost kusu a záměna balení stejného názvu.
UI proto odlišuje odhad, vždy žádá schválení a nabízí skutečně zvážené množství.
Vysvětlení AI není ověření hodnoty; obsluha musí rozeznat doložený obsah,
vlastní měření a pracovní odhad.

## Otevřené otázky

Žádná blokující produktová otázka po odpovědích uživatele nezůstává.
Konkrétní názvy polí a strukturu validačních funkcí lze upřesnit při implementaci;
změna rozsahu nebo odstranění explicitního schvalování vyžaduje domluvu.
Referenční databáze hustot, EAN a převody v recepturách jsou případná další etapa.

## Průběh implementace

- Ověřen nejnovější `origin/main` po fetch: `e8ae61b`, včetně sloučeného PR #168.
  Související tok se od podkladů plánu významně nezměnil.
- Dodáno: čistý Decimal výpočet a limity, aditivní migrace s vratným view,
  snapshoty, kontextová pravidla, hromadné lookupy, opt-in a archivace,
  serverové schválení vázané na ID a otisk, obnovení pravidel, AI schéma v2
  a prompt v3 se zpětným čtením v1, panel v editoru, historie a upozornění
  ve zdrojích cen a nových reportech. PIN a stará nákupní cesta zůstávají zachované.
- Regresní testy: směry, limity, balení, souhlas/podvržení/změny/pořadí,
  oddělené zapamatování, konflikty/verze/archivace, konstantní lookupy,
  dvě DB spojení, Req.Test, LiveView, neměnný report a migrace up/down
  v izolovaném schématu. Nejsou tvrzením o provedeném testovacím běhu.
- Ověření implementace: formatter s verzemi z `.tool-versions`, projektová
  kontrola formátování a kompilace bez varování. Lokální testy se podle
  AGENTS.md nespouštějí; výsledek GitHub CI ověří uživatel.
- Zbývá provozní kontrola se skutečnými doklady a mobilním editorem dle
  podmínek dokončení. Implementační PR neprovádí nasazení ani volání skutečné AI.
- Datové rozhodnutí: podpis balení obsahuje normalizovaný obsah a jednotku,
  nikoli zakoupený počet balení; různý počet stejného výrobku proto může
  dostat stejné pravidlo. Schválení vždy zahrnuje i skutečný počet balení.
