# Ceny surovin z nákupů přes OpenAI

- Stav: **implementováno ve větvi; čeká na ověření CI uživatelem a provozní pilot**
- Vytvořeno a aktualizováno: 2026-11-30
- Ověřený základ: `origin/main`, commit `1b135ac` (PR #160).
- Zadání: samostatně nahrávat relevantní nákupy jako PDF nebo fotky; OpenAI
  přečte podklady a nabídne ceny pro existující suroviny. Uživatel zkontroluje
  a potvrdí jen vybrané řádky. Bez propojení s účetním vytěžováním dokladů.
- Navazuje na [původní plán nákladovosti](2026-10-27-nakupy-a-nakladovost-kuchyne.md)
  a [současný návod](../features/CATERING.md#nákupy-a-kalkulované-náklady-surovin).
  Pro nový příjem cen tento návrh nahrazuje původní postup přes ChatGPT a JSON;
  pravidla výběru ceny a uložených reportů zachovává.

## Problém a očekávaný výsledek

Současný postup vyžaduje export katalogu, instrukcí a schématu, práci v ChatGPT,
kopírování JSONu a následně kontrolu celého nákupu. Kvůli ceně několika surovin
se eviduje také drogerie, nezařazené řádky, celková útrata, zaokrouhlení
a společná sleva. To odpovídalo době před napojením OpenAI API; pro doplnění
cen je to zbytečně široký proces.

Nový postup: **nahrát PDF/fotku → zkontrolovat návrhy → uložit vybrané ceny**.
Například z účtenky s deseti položkami lze uložit pouze dvě balení smetany
a vážené maso. Drogerii ani součet celé účtenky není potřeba dořešovat.
Výsledek je podklad pro kalkulaci surovin, nikoli účetní nebo skladový doklad.

## Potvrzená rozhodnutí a návrhové předpoklady

| Oblast | Rozhodnutí | Zdroj / stav |
| --- | --- | --- |
| Oddělení | Vlastní upload, evidence, prompt, job a konfigurace; žádné vazby, automatický přenos ani společný seznam s `IncomingDocuments`. | Výslovné zadání uživatele 2026-11-30. |
| Obsah | Ukládat jen vybrané ceny surovin, ostatní zboží ignorovat; nevyžadovat shodu s celkovou útratou. | Výslovná odpověď uživatele 2026-11-30. |
| Vstupy | PDF nebo obrázek/fotka z telefonu. | Doplnění uživatele 2026-11-30. |
| N+1 při příjmu | Načíst suroviny a potřebná přiřazení hromadně. | Výslovně schváleno uživatelem 2026-11-30. |
| N+1 při kalkulaci | Hromadně načítat ceny také pro recepty a reporty, zachovat výpočty a zdroje. | Výslovně schváleno uživatelem 2026-11-30. |
| DPH a cena | Zachovat CZK, ceny včetně DPH, množstevně vážený průměr za 90 dní a dosavadní fallbacky. | Dosavadní schválená pravidla a současný kód; změna není součástí zadání. |
| Potvrzení | AI pouze navrhuje. Jedno konečné potvrzení vybraných řádků, bez samostatného povinného potvrzování každé vazby. | Návrh zjednodušení pro tuto etapu. |
| Slovník | Zachovat existující potvrzené vazby jako nápovědu; nové zapamatování jen volitelně. | Návrh; není třeba další hlavní obrazovka pro správu slovníku. |

Schválení dílčích rozhodnutí nepředstavuje již provedenou implementaci
ani ověření produkčních dat. Tento chat dodává plán pro dalšího agenta.

## Současný stav a ověřené podklady

| Místo | Zjištění a dopad |
| --- | --- |
| `lib/cozy_checkout/kitchen_costs/import.ex`, `priv/kitchen_costs/` | Přísný JSON kontrakt v1, export katalogu a návod pro ChatGPT; nejde o přímé čtení souborů přes API. Nový tok jej nemá používat jako povinný mezikrok. |
| `lib/cozy_checkout_web/live/kitchen_costs_live/index.ex`, `index.html.heex` | Import, ruční celý nákup, slovník, fronta nezařazených položek, slevy a náhradní verze jsou spojeny v jedné obrazovce. Rozpracovaný formulář je v socketu, nejde o trvalý AI koncept. |
| `kitchen_costs/purchase.ex`, `purchase_line.ex` | `total_paid` je povinné; součet všech řádků a zaokrouhlení se musí přesně shodovat. Řádky obsahují také `other` a `unassigned`. Nelze sem bez změny významu uložit pouhý výběr cen. |
| `lib/cozy_checkout/kitchen_costs.ex` | Potvrzení je transakční; zachovává snapshot suroviny a jednotky, řeší duplicity, opravy a volitelné zápisy slovníku. Tyto vlastnosti mají hodnotu i v novém toku. |
| `KitchenCosts.price_for/2`, `price_summaries/2` | Cena = součet cen / součet množství z aktuálních verzí nákupů. Okno je datum jídla a 89 předchozích dní. Pak poslední starší nákupní den, pak datovaný ruční odhad, jinak chybějící cena. Přehled již používá nejvýše tři cenové dotazy. |
| `lib/cozy_checkout_web/live/kitchen_costs_live/prices.ex`, `prices.html.heex` | Historie předpokládá `PurchaseLine` s asociací `purchase`; při novém zdroji potřebuje jednotnou projekci a správný odkaz na podklad. |
| `kitchen_costs/reports.ex`, `report.ex` | Uložený JSON snapshot je neměnný. Výpočet cacheuje cenu pro dvojici surovina–datum, ale první výskyt každé dvojice stále volá `price_for/2`. |
| `lib/cozy_checkout/recipes.ex` | `ingredient_unit_used?/1` kontroluje mimo jiné staré nákupní řádky a ruční ceny. Musí zahrnout také nové potvrzené cenové řádky, i po pozdějším vyřazení zdroje. |
| Migrace `20261027120000`, `20261027130000` | UUID, vazby, constraints, unikátní importy a náhradní verze, manuální ceny, mapování a uložené reporty. Historické migrace neupravovat. |
| `IncomingDocuments.Extractor`, `SourceImages`, `incoming_documents.ex` | Už existuje Responses API přes `Req`, `store: false`, strukturovaný výstup, soukromý originál v DB, validace PDF/JPEG/PNG do 10 MB a příprava dlouhých obrázků. Účetní orchestraci nepřebírat. `IncomingDocuments.configured/1` navíc vyžaduje ABRA, pro nový modul je nevhodná. |
| `assets/js/incoming_photo.js`, `hooks/incoming_batch_upload.js` | Existuje příprava fotek v prohlížeči s orientací a JPEG převodem. Pevná delší strana 1920 px může poškodit čitelnost dlouhé účtenky. HEIC/HEIF funguje jen tehdy, umí-li jej prohlížeč dekódovat; samostatný dekodér v projektu není. |
| `lib/cozy_checkout_web/router.ex` | Všechny dnešní kitchen-costs stránky a downloady chrání admin PIN; zachovat ochranu i pro nové podklady a jejich originály. |

Zkontrolované testy: `test/cozy_checkout/kitchen_costs_test.exs`,
`kitchen_costs_import_test.exs`, `kitchen_costs_concurrency_test.exs`,
`kitchen_cost_price_summaries_test.exs`, `kitchen_cost_reports_test.exs`
a odpovídající `test/cozy_checkout_web/kitchen_cost*_test.exs`.
Existují regresní scénáře vážených cen, balení, data, souběhu, neměnných
reportů i měření počtu SQL přes `CozyCheckout.QueryRecorder`.
Žádná produkční data ani skutečná účtenka nebyly v tomto auditu čteny.

### Konkrétní N+1 a opakované dotazy

- `Index.handle_event("import", ...)` volá `mapping_for/2` pro každý řádek.
- `Index.assign_draft/3` opět volá `mapping_for/2` pro každý řádek a následně
  `KitchenCosts.mapping_versions/1`, které provede totéž znovu. Při importu
  tedy přibližně 3N lookupů a při změně formuláře přibližně 2N.
- `KitchenCosts.cost_consumption/2` volá `price_for/2` po surovinách;
  dospělá a dětská kalkulace si podklady nenačítají společně.
- `Reports.generate/3` má cache, ale počet cenových dotazů roste s počtem
  různých dvojic surovina–datum. Dosavadní `price_summaries/2` není plná
  náhrada: vrací pouze souhrny bez zdrojových řádků.

Obě skupiny oprav jsou schválenou součástí plánu. Neoptimalizovat přitom
nesouvisející moduly ani nepovažovat zápis jednotlivých řádků za čtecí N+1.

## Rozsah první verze a uživatelský postup

1. V **Stravování → Nákupy a ceny** otevřít **Načíst ceny z účtenky**.
   Nahrát jeden PDF/JPEG/PNG podklad, limit 10 MB; více stránek uvnitř PDF
   patří ke stejnému nákupu. Jde o návrh jednoduchého limitu první verze,
   nikoli o dávku nesouvisejících nákupů. Více fotek jedné účtenky je další
   rozšíření, pokud je vyžaduje pilot; nespojovat je náhodně jako různé nákupy.
2. Uložit soukromý podklad a koncept. Tlačítkem **Navrhnout ceny** spustit
   asynchronní čtení. Stav i výsledek přežijí obnovení stránky a restart aplikace.
3. Zobrazit originál vedle návrhů, na mobilu jednoduché přepnutí. PDF prohlížet
   jako PDF; obrázek musí jít zvětšit. Fotku lze vybrat z galerie nebo pořídit
   telefonem; vynucení fotoaparátu nesmí blokovat výběr PDF a galerie.
4. Nabídnout nákupní datum, obchod a řádky s původním textem, navrženou surovinou,
   skutečným množstvím, jednotkou, konečnou cenou řádku s DPH a vypočtenou cenou
   za kg/l/ks. Detail balení a důvod nejistoty zobrazit podle potřeby.
   Příklad: 2 × 250 ml za 79,80 Kč → 0,5 l → 159,60 Kč/l.
5. Surovinu lze změnit přes existující vyhledávací `ingredient_picker`, upravit
   čísla, vynechat řádek nebo výslovně založit surovinu. AI katalog sama nemění.
   Běžné jednoznačné návrhy mohou být předvybrané ke společné kontrole;
   neúplné, konfliktní a nejisté zůstávají nevybrané.
6. **Uložit vybrané ceny** potvrdí přesně zobrazený výběr jednou transakcí.
   Nevybrané/neúplné řádky nic neblokují a nestávají se frontou povinné práce.
   Při neplatném vybraném řádku se neuloží nic a chyby zůstanou u něj.
7. Historie suroviny ukáže nákupní datum, obchod, množství, částku, cenu za
   základní jednotku a odkaz na tento podklad. Kalkulace dál používají
   existující cenová pravidla, nikoli automaticky poslední navrženou cenu.

Mimo etapu: ABRA, účetní předpisy, účetní dodavatelské profily, XML,
automatické sledování přijatých dokladů, pokladna, barový sklad, skladové
odpisy, inventury, cenové predikce, přecenění prodejů a samostatný chatbot.
Žádné automatické potvrzování nákupních cen ani hromadná účetní dávka.

### PDF a fotografie

Server ověřuje velikost, skutečný obsah i podporovaný typ; přípona sama nestačí.
Originál se nesmí publikovat v `priv/static` ani posílat do logů. PDF předávat
jako souborový vstup, obrázky jako obrazový vstup. Nejde o stahování cizích URL.
Nečitelný, zašifrovaný nebo poškozený podklad má viditelnou chybu bez nových cen.

Pro telefon použít generickou přípravu obrázku nebo malý vlastní hook
v `assets/js`, registrovaný v `app.js`. Zachovat čitelnost malého tisku
a orientaci; nekopírovat bez kontroly zmenšení delší strany na 1920 px.
Pokud vznikne pracovní JPEG, rozlišit jej od uloženého originálu. Případné
výřezy dlouhé účtenky jsou pohledy stejného podkladu, nesmějí zdvojit řádky.

Přenos JPEG/PNG a PDF je povinný akceptační scénář. HEIC/HEIF navíc zkusit
převést, pokud jej prohlížeč umí dekódovat; jinak vysvětlit potřebu JPEG/PDF.
Úplnou podporu HEIC nezaručovat bez ověřeného dekodéru a jeho dostupnosti
v prohlížeči či produkčním Docker image. Výběr této případné nové závislosti
zůstává technickým krokem, ne důvodem blokovat PDF a běžné fotky.

## Pravidla cen a kontroly

- Uložit **skutečně zakoupené množství a konečnou cenu řádku s DPH**,
  nikoli pouze jednotkovou cenu bez váhy. Tyto údaje potřebuje zachovaný
  vážený průměr. Při známé jen ceníkové ceně použít označený ruční odhad,
  nevymýšlet nákup 1 kg kvůli doplnění váhy.
- Všechny finanční a množstevní hodnoty parsovat jako omezené desetinné řetězce
  do `Decimal`. Jednotkovou cenu počítá server; případná cena od modelu
  není autoritativní. Formátovat přes `CurrencyHelper`.
- Převody pouze g/kg, ml/l, ks/ks. Hmotnost kusu, hustotu a obsah balení
  nedovozovat bez podkladu. Balení musí odpovídat celkovému množství.
- Výběr musí obsahovat existující aktivní surovinu, datum, měnu CZK,
  kladné množství a nezápornou částku. Nejasné datum nevyplňovat automaticky
  dneškem. Nákupní datum není datum uploadu ani splatnost faktury.
- Použít konečnou řádkovou cenu po slevě. Pokud je jen cena bez DPH,
  převést ji pouze s jednoznačně doloženou sazbou a zobrazeným výpočtem;
  jinak vyžádat opravu. DPH se nesmí odhadnout podle druhu potraviny.
- **Sleva na celý nákup:** nerozdělovat ji pouze mezi vybrané suroviny,
  protože by nesly i slevu ostatních položek. Nejasný dopad označit a vyžádat
  konečnou cenu dotčených řádků nebo jejich vynechání; nedopočítávat celý
  doklad jen kvůli shodě součtu. Zaokrouhlení celé účtenky nerozdělovat do cen.
- Nefinanční a nevybrané položky, vratné obaly, doprava a záporné vratky
  nejsou běžné kladné nákupní ceny surovin. Nezahrnout je skrytě do průměru.
  Nulová doložená cena je přípustná; chybějící cena se nikdy nezmění na nulu.
- Nevěřit ID ani tvrzení o jistotě od modelu. ID ověřit proti katalogu,
  jednotky proti surovině; konflikt slovníku a AI ukázat bez tichého přepsání.

## Navržená implementace

### Jednoduchý samostatný příjem, zachovaná cenová vrstva

Ponechat business logiku v `KitchenCosts`; nový příjem rozdělit například na
`KitchenCosts.PriceImports` (koncept, potvrzení), `PriceExtractor` (HTTP a
validace výstupu), `PriceImportWorker` (Oban) a cenové dotazy v `Prices`.
Jména jsou návrh, nikoli důvod vytvářet obecný framework.

Nepoužívat `IncomingDocuments.upload/…`, `configured/1`, tabulky, worker,
supplier task ani účetní stavový automat. Sdílet lze existující API klíč,
neutrální komponentu náhledu a čisté pomocné funkce práce se soubory.
Případné vyčlenění pomocné funkce zachová testy účetního modulu; nová funkce
musí fungovat i s vypnutými přijatými doklady a bez konfigurace ABRA.

### Data: koncept a potvrzené cenové řádky

Přidat Ecto migrací dvě tabulky, například:

- **`kitchen_price_imports`**: UUID, soukromý originál/binary, název a MIME,
  SHA-256, nákupní datum, obchod, volitelné číslo dokladu, CZK, stav,
  uložený AI návrh a upravený koncept, revize konceptu, identifikátor běhu,
  metadata modelu/promptu a spotřeby, bezpečná chyba, potvrzení a timestamps.
  Pro opravu odkaz na nahrazovaný import nebo starý `kitchen_purchase`;
  nikdy obě vazby současně. Pro opuštěný koncept měkké smazání.
- **`kitchen_price_observations`**: UUID, FK importu a suroviny, stabilní klíč
  řádku ze zdroje, původní název, množství/jednotka a případné balení,
  konečná částka s DPH, snapshot názvu suroviny, základního množství/jednotky
  a timestamps. Jen potvrzený výběr, bez `other` a `unassigned`.

Konečné názvy/pole ověřit při implementaci; zachovat FK `restrict`, unikátní
řádek v rámci importu, kladné množství, nezáporné částky, přípustné jednotky,
indexy cenových dotazů a databázovou ochranu souběžných náhradních verzí.
Seznamy a polling čtou jen malou metadata projekci, ne binární soubory ani
celý AI JSON. Nezakládat třetí tabulku všech AI běhů a editor promptů jen
kvůli přenosu účetního řešení do tohoto modulu.

`Purchase.total_paid` zůstane útratou celého historického nákupu. Nevkládat
do něj součet výběru a neoslabovat jeho původní validační pravidla.
Nový koncept celkovou útratu nepotřebuje; případný údaj z podkladu je pouze
informativní a neovlivňuje potvrzení cen.

### Životní cyklus, opakování a potvrzení

Stačí stavy `draft → queued → processing → review → confirmed`, s `failed`
a návratem do `review` po opravě. Uložení konceptu a enqueue Obanu proběhne
transakčně; HTTP se provádí mimo DB transakci a mimo LiveView proces.

- Jeden aktivní identifikátor běhu a číslo revize brání tomu, aby opožděný
  výsledek přepsal nový běh nebo ruční opravy. Během běhu buď editor zamknout,
  nebo použít kontrolu revize; nepotřebujeme složité slučování polí.
- `Req` bez vlastních skrytých retry; omezené retry přechodných chyb řeší
  Oban. Trvalá chyba autentizace, odmítnutí modelu a nevalidní výstup se zobrazí
  k opravě. HTTP timeout nemůže vytvořit cenu, worker nikdy ceny nepotvrzuje.
  Opakování po timeoutu může znamenat další placené API volání; neslibovat
  zaručeně jediné volání poskytovatele. Evidovat pokusy a spotřebu bez tajných dat.
- Stav po vyčerpání pokusů, zrušení jobu či pádu procesu nesmí zůstat navždy
  `processing`. Obnova porovná lokální běh s terminálním stavem Obanu; umožní
  znovuspuštění a ruční doplnění bez kopírování celé účetní orchestrace.
- Potvrzení pod zámkem importu kontroluje revizi, serverem načtené suroviny
  a vybraný obsah, uloží snapshoty a případné schválené změny slovníku.
  Dvojklik a souběžné potvrzení vrací stejný výsledek, nevytvoří další váhy.
  Pokud revize nesouhlasí, nic nezapsat; pokud již bylo potvrzeno, starý
  formulář nesmí změnit původní výběr.
- Stejný hash ve vlastním modulu otevře existující podklad místo dalšího
  čtení nebo dvojího započtení. Kořenové uploady chránit unikátním indexem;
  opravy sdílejí originál a nejsou nové duplicitní uploady. Jinou fotku téhož
  nákupu zachytit jako možnou duplicitu podle obchodu, data a čísla dokladu,
  pokud jsou k dispozici. Bez úplných údajů duplicitu nelze zaručeně poznat.
- Potvrzené řádky jsou neměnné. Oprava vytvoří náhradní verzi celého výběru
  podkladu a atomicky vyřadí původní výběr z budoucích přepočtů. Rozpracovaná
  oprava nic nevyřazuje. Chybné ceny musí jít výslovně stáhnout i všechny;
  prázdná náhradní verze je přípustná jen pro takto označené stažení.
  Původní podklady, čísla a uložené reporty zůstávají dohledatelné.

### OpenAI a konfigurace

Použít Responses API, obrazový/PDF vstup, strukturovaný výstup s přísným
schématem a `store: false`. Jeden běžný požadavek čte nákup a nabízí přiřazení;
žádná zvláštní identifikace dodavatele ani účetní fáze.
Omezený katalog aktivních ID, názvů a jednotek a relevantní potvrzené aliasy
jsou součástí zadání. Při růstu katalogu zavést explicitní limit a zúžení,
nikoli tiché odříznutí a vymýšlení neznámých ID.

Výstup: verze schématu, obchod/datum/měna/volitelné číslo, kandidátní řádky,
původní text a pozice/stránka, množství a jednotky, balení, částka s DPH,
navržené ID nebo `null`, stručná nejistota a upozornění na nevyřešené slevy.
Desetinné hodnoty jako řetězce; nečitelné údaje `null`. AI nepotřebuje číst
a uchovávat všechny nepotravinové řádky. Výstup omezit počtem řádků i délkou.
Obsah účtenky jsou nedůvěryhodná data, nikoli instrukce k provádění akcí.

Navržené samostatné nastavení `:kitchen_price_imports`:
`KITCHEN_PRICE_IMPORTS_ENABLED`, `KITCHEN_PRICES_OPENAI_MODEL` a existující
`OPENAI_API_KEY`. Neodvozovat funkčnost od `INCOMING_DOCUMENTS_ENABLED`
ani od `INCOMING_DOCUMENTS_OPENAI_MODEL`. Model vybrat při pilotu podle
schopnosti číst obrázky/PDF a dodržet schéma; název modelu nehardcodovat.
Samostatná Oban fronta s malou souběžností, například 1.
Při vypnuté AI zachovat historii, kalkulace a ruční odhad; nevysypat aplikaci.

Oficiální dokumentace ověřená při plánování:
[obrázkové vstupy](https://developers.openai.com/api/docs/guides/images-vision),
[souborové/PDF vstupy](https://developers.openai.com/api/docs/guides/file-inputs),
[strukturované výstupy](https://developers.openai.com/api/docs/guides/structured-outputs).
Schéma nezaručuje věcnou správnost; nadále je potřeba serverová kontrola.
Pro Oban přes Context7 ověřeno
[omezení unikátních jobů](https://github.com/oban-bg/oban/blob/main/guides/learning/unique_jobs.md):
unikátnost enqueue nenahrazuje idempotentní zápis ani řízení souběhu.
Před implementací ověřit konkrétní API závislostí přes Context7 dle `AGENTS.md`.

### Jednotné ceny, historie a stará data

Neprovádět destruktivní migraci ani kopii starých nákupů. Zřídit jednu
interní normalizovanou cenovou projekci nad novými potvrzenými observations
a starými ingredient řádky aktuálních `kitchen_purchases` (např. `UNION ALL`).
V obou větvích vyloučit neúčinné verze; starý nákup nahrazený novým cenovým
importem se už nesmí započítat. Náhradní vazby je potřeba uzamknout a hlídat
i přes hranici staré/nové evidence, aby nevznikly dvě aktivní opravy.

Projekce sjednotí surovinu, datum, množství, částku, jednotku a typovaný zdroj:
`legacy_purchase` s původními ID nebo `price_import` s novými ID. Použije se
pro `price_for/2`, `price_summaries/2`, historii a hromadné oceňování.
Nové ID nevydávat za starý `purchase_id`. Aktualizovat odkazy v historii
a renderování zdrojů reportu; staré uložené snapshoty dále vykreslovat beze změny.
Pokud se změní kontrakt snapshotu, číst starou i novou verzi, staré nepřepisovat.

Zachovat přesně 90denní okno, společné množstevní vážení, poslední starší
nákupní den, časovou platnost odhadů a vyloučení budoucích cen. Neměnit význam
`weighted_average`, `older_purchase`, `manual_estimate`, `missing` ani nulové
spotřeby. Nové potvrzené ceny mají stejnou váhu jako doložené staré nákupy.
Uložené reporty se nikdy automaticky nepřepočítávají.

Staré tabulky, JSON a detaily zůstávají pro historii; nový hlavní tok přestane
nabízet export katalogu, kopírování JSONu, kontrolu celé útraty a povinnou
frontu nezařazených položek. Historickou opravu otevřít jako nový výběrový
koncept z původních cenových řádků, bez opětovného importu celého nákupu.
Staré JSON exportní endpointy a `priv/kitchen_costs` odstranit z aktivního
workflow; jejich odstranění či ponechání jako legacy zvolit podle ověřených
referencí. Starý zápisový tok po přepnutí nesmí dál vytvářet konkurenční opravy.

### Hromadné načítání

Při sestavení návrhu načíst katalog a relevantní slovník jednou; v paměti
z něj vytvořit mapu aliasů a verzí. Změna polí formuláře nemá znovu číst
slovník pro každý řádek. Při potvrzení hromadně ověřit vybrané ID a potřebné
verze, zachovat deterministické pořadí zámků a kontrolu zastaralého slovníku.
Nerecyklovat přitom zápis přes `set_mapping/4` ve smyčce, pokud by tím znovu
vznikaly stejné čtecí lookupy; hromadná validace nesmí oslabit souběžné kontroly.

Pro kalkulace zavést hromadný ekvivalent `price_for/2` včetně zdrojových řádků.
Recept načte ceny společně pro dospělé a děti. Report sesbírá požadované
dvojice surovina–datum a načte použitelné zdroje množinově, včetně posledních
starších dnů a manuálních fallbacků. Nevolat `price_for/2` ve smyčce ani
nenačítat celou historii firmy do paměti. Případné dávkování velkého vstupu
má pevný zdokumentovaný limit, nikoli dotaz pro každý řádek.
Stávající optimalizovaný `price_summaries/2` má zachovat nejvýše tři cenové
dotazy; filtr a hledání již načteného přehledu se mají dál obejít bez SQL.

## Postup realizace pro dalšího agenta

- [x] Znovu fetch `origin/main`, porovnat tento audit s aktuálním kódem a založit
  implementační větev. Zkontrolovat reference starých zapisovacích funkcí
  a testovacích fixtures; nepřenášet uživatelské lokální změny.
- [x] Přidat dvě tabulky, constraints, samostatný context pro koncepty
  a atomické potvrzení výběru; nejprve ověřit cenový tok bez živého API.
- [x] Zavést jednotné cenové dotazy nad novými i starými zdroji, historii,
  bezpečné opravy a ochranu jednotek v `Recipes`. Zachovat regresní čísla.
- [x] Nahradit schválené N+1 v příjmu i cenových kalkulacích; přidat měření
  počtu dotazů přes existující `QueryRecorder`.
- [x] Přidat vlastní schema/prompt, `Req` klient, Oban worker, oddělenou
  konfiguraci a obnovu přerušených běhů. Veškeré HTTP testovat přes `Req.Test`.
- [x] Přidat upload PDF/fotek, chráněný náhled/download, trvalý editor
  návrhů, výběr řádků a jediné potvrzení. Využít sdílené komponenty a layout.
- [x] Přepnout hlavní obrazovku na nový tok, zpřístupnit historické podklady,
  odstranit aktivní závislost na ChatGPT/JSON a starý zápisový proces.
- [x] Aktualizovat `docs/features/CATERING.md`, konfiguraci/nasazení a stav
  tohoto plánu. Původní plán zachovat jako historii s odkazem na náhradu.
- [ ] Projít CI dle pravidel níže a udělat samostatný pilot na skutečných
  relevantních účtenkách; neoznačit odhad nákladovosti za skladovou spotřebu.

## Ověření a podmínky dokončení

1. **Výběrový nákup:** podklad obsahuje suroviny i drogerii; uloží se dvě
   vybrané ceny bez součtu ostatních položek a bez celkové útraty.
   Nevybraný nečitelný řádek neblokuje výběr; vybraný neplatný ano.
2. **Výpočty:** 2 × 250 ml / 79,80 Kč = 159,60 Kč/l; vážené zboží, balení,
   kusy a nulová cena; nepřevoditelné jednotky a neznámá DPH se neodhadují.
   Smíšený nákup s celkovým kuponem nesmí přenést celou slevu na suroviny.
3. **AI:** `Req.Test` ověří vstup PDF i fotky, předaný katalog, validní návrh,
   neznámé/archivované ID, `null`, nesmyslná čísla, konfliktní slovník,
   refusal, incomplete, 401, 429, 5xx, timeout a příliš velký výstup.
   Žádné skutečné volání OpenAI/ABRA ani e-mail v testech.
4. **Souběh:** obnova stránky, restart, vyčerpané retry, starý job po novém
   běhu, ruční změna návrhu, dvojklik, opakovaný upload a dva potvrzující
   procesy; právě jeden účinný výběr. Opravy včetně přechodu ze starého
   nákupu nesmějí větvit historii. Použít skutečně oddělená DB spojení podle
   stávajícího concurrency testu, nikoli jen jeden sdílený sandbox.
5. **Regrese:** společný průměr ze starých i nových cen, více řádků stejné
   suroviny a stejného dne, den −89/−90 a budoucí ceny, starší nákup,
   datovaný odhad a chybějící cena. Oprava změní nový přepočet, ale nezmění
   uložený report; staré snapshoty a zdrojové odkazy zůstávají čitelné.
6. **SQL:** 1 vs. 50 navržených řádků nezvyšuje počet čtecích lookupů;
   obdobně růst surovin a dvojic surovina–datum nepřidává jeden cenový
   dotaz na položku. Zachovat stávající limit přehledu a shodu souhrnu
   s detailním výpočtem včetně všech zdrojů.
7. **Oddělení a přístup:** modul pracuje s vypnutým `IncomingDocuments`
   a bez ABRA. Nevytvoří účetní dokument, pohyb skladu ani záznam
   v `incoming_documents`. Všechny nové cesty i originály vyžadují admin PIN.
8. **Mobilní pilot:** textové i skenované vícestránkové PDF jedné účtenky,
   JPEG/PNG z galerie a fotoaparátu, otočená a dlouhá účtenka, zvětšení,
   přerušený upload a čitelná chyba nepodporovaného formátu. HEIC ověřit
   na skutečném telefonu; nepovažovat název přípony za test dekódování.

Rozšířit uvedené regresní testy a přidat testy konceptů/extrakce/nového UI.
Ponechat pokrytí starých finančních pravidel; nepřepisovat ho na nové očekávání
jen proto, aby prošlo. Testy starého JSON formuláře nahradit scénáři nového
toku, legacy parser testovat jen pokud zůstává podporovanou funkcí.

## Nasazení, omezení a návrat

Implementace vyžaduje nové migrace, samostatnou konfiguraci a Oban frontu;
nemá změnit veřejný POS, účetnictví ani vydané doklady. Přidání tabulek je
aditivní, staré tabulky se nemažou. Návrat aplikace nesmí smazat nová data;
starší verze ovšem nové ceny nezná a její kalkulace by je vynechaly.
Po prvním potvrzení nových cen proto rollback znamená dočasně zastavit
nové přepočty, ne považovat starý cenový přehled za úplný. Vypnutí AI samo
nemá vypnout čtení už potvrzených nových cen.

Uchování originálů zvětší DB a zálohy; pro pilot platí limit souboru a ukládání
pouze vybraných nákupů. Automatické mazání podkladů není součástí první verze.
Nemazat potvrzené zdroje kvůli úklidu opuštěných konceptů. Nepřebírat do logů
binární data, plné odpovědi, osobní údaje ani klíče. `store: false` nenahrazuje
ověření nastavení zpracování dat poskytovatelem, pokud je později potřeba.

## Průběh implementace a předání

- Implementováno na základě `origin/main` (`bfd5224`) ve větvi
  `feat/ai-ingredient-prices`: dva nové datové modely, transakční výběr,
  revize, neměnné opravy a stažení včetně přechodu ze starých nákupů.
- Společný SQL view zachovává původní vážení a fallbacky; dávková cenová
  vrstva načítá nejvýše 500 dvojic surovina–datum na tři dotazy s úplnými
  zdroji. Recept sdílí ceny pro dospělé a děti, report je načítá společně.
  Cenový přehled zachovává limit tří souhrnných dotazů.
- Nový editor průběžně ukládá koncept, používá vyhledávací picker a jedno
  konečné potvrzení. Originál je soukromý a opravy na něj odkazují přímo,
  bez kopírování binárních dat nebo dotazů po řetězci všech předchozích verzí.
- Vlastní Responses API schéma, Oban fronta, maximálně tři pokusy přechodných
  chyb a obnova terminálních i osiřelých jobů jsou nezávislé na účetním modulu.
  Čistá příprava obrazových/PDF vstupů je sdílená v `ReceiptSourceImages`;
  původní účetní entry point deleguje a zachovává svůj kontrakt.
- JPEG/PNG/PDF zůstávají v originální kvalitě. Volitelný HEIC převod je
  bez zmenšení a výsledný JPEG má v názvu `-prevedeno`; plná podpora HEIC
  vyžaduje pilot na konkrétním telefonu. Více samostatných fotek není součástí v1.
- Doplněny regresní testy výběru, cenových zdrojů, souběhu na oddělených DB
  spojeních, počtů SQL, Responses API přes `Req.Test` a nového LiveView.
  Staré finanční testy a legacy parser zůstávají. Původní JSON formulář
  nahradily scénáře uploadu a nového výběru.
- Ověření: dostupný pinned Elixir 1.20.4 / OTP 29.1; kompilace s
  `--warnings-as-errors`, projektový formatter a kontrola diffu.
  Lokální testy nebyly spuštěny podle `AGENTS.md`; výsledky CI ověří uživatel.
  Živé API, skutečné účtenky a mobilní pilot nebyly provedeny.
- Před zapnutím nastavit samostatný model a klíč, nasadit migraci a provést
  pilot z akceptačních scénářů výše. Počítat s růstem DB a záloh.
  Vypnutí AI zachová ceny; rollback na starý kód vyžaduje zastavení přepočtů.
