# Uložené a upravitelné nákupní seznamy

- Stav: **implementováno, čeká na ověření CI a nasazení**.
- Vytvořeno: 2026-12-17
- Aktualizováno: 2026-12-17
- Podklad: požadavek uživatele na uložený nákup z plánu jídel, vlastní úpravy,
  odebírání a přidávání surovin a poznámku u každé položky.
- Ověřeno proti `origin/main` na commitu `6fbacc7` (včetně PR #243).
- Související dokumentace: [Nákup pro kuchyň](../features/CATERING.md#nákup-pro-kuchyň),
  [Evidence mrazáku](2026-10-28-evidence-mrazaku.md).

## Problém a očekávaný výsledek

Současný nákup dobře počítá potřebu z jídelního plánu. Před cestou do obchodu
ale potřebujeme připravit vlastní seznam: něco už máme, něčeho koupíme méně,
něco přidáme a k položce napíšeme například „Lidl, akce do neděle“.
Seznam musí přežít zavření stránky a být dostupný i na telefonu.

Navržené řešení je **samostatná uložená kopie výpočtu**. Následné změny menu,
porcí či receptů ji automaticky nepřepisují. Živý výpočet zůstává dostupný
pro další plánování. Vlastní úpravy nákupu nemění recepty ani jejich normy.

## Současný stav a podklady

Ověřeno v kódu, schématech, migracích, dokumentaci a existujících testech:

- `Kitchen.ShoppingList.generate/3` počítá období a volitelně jednu rezervaci.
  Sčítá hlavní recepty i doplňky, zachovává zdroje a až potom zaokrouhluje
  balení. `exclude_recipes/2` vyřazuje příspěvky receptů před zaokrouhlením.
- `ShoppingLive.Index` nabízí hledání, kategorie, způsob nákupu, rozbalení
  použití, nákupní nastavení a tisk. Úprava nákupního nastavení dnes zapisuje
  do společného katalogu surovin; není to změna jednoho seznamu.
- `ShoppingChecklist` v aktuálním `main` drží odškrtnutí pouze v paměti hooku
  během otevření stránky, nikoli trvale v `localStorage`. Otisk položky chrání
  před přenosem odškrtnutí na změněné množství či zdroje.
  `ShoppingExclusions` ukládá do `localStorage` vyřazené recepty.
- `Kitchen.ShoppingPrint`, `ShoppingPrintController` a `shopping_pdf.css`
  vytvářejí hotové PDF se dvěma pevnými sloupci a upozorněními na neúplnost.
  Současný export znovu počítá aktuální podklady; uložený seznam potřebuje
  vlastní načtení z databáze.
- `Recipes.Ingredient` má UUID, kategorii přes `category_id`, základní jednotku
  kg/l/ks, nákupní nastavení, poznámku, archivaci a optimistický zámek.
  `Recipes.create_ingredient/1` ověřuje i aktivní kategorii a unikátní název.
- `KitchenComponents.ingredient_picker` / `searchable_picker` hledají bez
  diakritiky podle názvu, kategorie a poznámky. `RecipeLive.CategoryPicker`
  umožňuje také založit kategorii přímo ve formuláři.
- `Recipes.compatible?/2`, `to_base/3` a `format_quantity/2` již řeší g/kg,
  ml/l a české zobrazení množství. Neodhadují převody kusů na hmotnost.
- `Kitchen.Freezer` poskytuje informaci o zásobách, nic automaticky neodečítá.
  Uložené nákladové reporty v `KitchenCosts` jsou jiná funkce.
- Relevantní regrese jsou v `shopping_list_test.exs`, `shopping_live_test.exs`,
  `shopping_print_controller_test.exs`, `shopping_checklist_test.mjs` a
  `test/browser/shopping_print_test.py`.

## Rozsah

### Požadováno uživatelem

- Uložit seznam z existujícího jídelního plánu a znovu jej otevřít.
- Upravit seznam, odebrat nepotřebné položky a přidat další.
- Vybírat ze společného katalogu a snadno založit novou surovinu.
- U každé položky mít vlastní poznámku.
- Snadné ovládání a minimum vysvětlujících textů.

### Doporučené součásti první verze

- Úprava množství, pokud máme část zásoby nebo chceme jinou rezervu.
- Trvalé odškrtnutí a pohled **K nákupu / Vše**, dostupné po novém otevření
  i na jiném zařízení pod stejným admin přístupem.
- Vrácení omylem odebrané položky a archivace celého seznamu.
- Tisk uloženého seznamu včetně poznámek.
- Ochrana před duplicitními položkami a přepsáním souběžné úpravy.

### Později podle používání

Seskupení podle obchodu, kopírování starého seznamu a průběžná spolupráce
více nakupujících bez obnovení stránky. Nyní stačí obchod v poznámce a
kategorie z katalogu. Zjišťování akcí, odhady ceny celého nákupu, automatické
odečítání zásob, nákupní doklady, offline režim a slučování změn jídelního
plánu do rozpracovaného seznamu nejsou součástí první verze.

## Navržené řešení

### 1. Uložení z nákupu

Na současné obrazovce **Nákup** přidat hlavní akci **Uložit seznam** a vedle
ní odkaz **Uložené seznamy**. Název předvyplnit podle období a vybrané skupiny;
uživatel jej může později změnit přímo v detailu. Uložení rovnou otevře detail,
bez povinného pojmenovacího dialogu.

Přebírat celé období a skupinu po vyřazení receptů. Hledání, kategorie a
způsob nákupu jsou jen zobrazení a nesmějí nepozorovaně zúžit uložený obsah.
Platné odškrtnutí aktuální stránky převzít jako vyřízené položky; ověřovat
otisky na serveru. Po otevření je výchozí pohled **K nákupu**, vyřízené lze
zobrazit a vrátit. Vyřazení receptů uložit do podkladů seznamu; pozdější
nastavení jiného prohlížeče už jeho obsah neovlivní.

Server sestaví snapshot sám z období, rezervace a ověřených vyřazení.
Pokud se proti zobrazenému výpočtu změnily podklady, obnoví výpočet a krátce
oznámí „Podklady se změnily. Zkontrolujte seznam a uložte ho znovu.“
Nepoužívat klientem zaslaná množství jako zdroj výpočtu.
Uložení hlavičky a všech řádků je jedna transakce. Token vytvoření zabrání
dvojímu seznamu při dvojkliku či opakování požadavku po výpadku.

Seznam s chybějícími podklady lze uložit, ale zachová upozornění. Řádek bez
vypočteného nákupního množství má **Doplnit množství**, nikoli nulu; do jeho
doplnění jej nelze odškrtnout. Prázdný výpočet se uloží jako prázdný seznam
s akcí **Přidat položku**, bez vymyšlených surovin.

### 2. Detail a jednoduché úpravy

Hlavička: název, období/skupina, **Přidat položku**, **Tisk**. Vedlejší akce
pro přejmenování a archivaci do nabídky. Nad řádky hledání a přepnutí
**K nákupu / Vše** s počtem zbývajících položek. Zachovat řazení po kategoriích.

Každý řádek zobrazuje checkbox, název, množství a případnou poznámku.
Checkbox znamená **Vyřízeno** — máme nebo už jsme koupili; lze jej vrátit.
Kliknutí na množství či ikonu tužky otevře přímo v daném řádku kompaktní editor
množství a poznámky s akcí **Uložit**, bez modalu. Checkbox se ukládá okamžitě, formulář potvrzením; není zde
další tlačítko pro ukládání celého seznamu.

**Odebrat** schová řádek a nabídne **Vrátit**. Sekce **Odebrané** zůstává
dostupná v nabídce i po obnovení stránky. Vrácení obnoví původní údaje,
poznámku a stav. Nemazat surovinu z katalogu. Archivace seznamu jej přesune
do přehledu **Archivované**, odkud jej lze obnovit; první verze nepotřebuje
nevratné mazání.

Množství a poznámka se mění pouze v tomto seznamu. Nákupní nastavení katalogu
zůstane oddělené od úpravy řádku, aby změna jednoho nákupu neovlivnila další.
Poznámka je prostý text do 1 000 znaků, nezapisuje se do `Ingredient.notes`.
Prázdná poznámka nezabírá místo. Ručně upravené množství se znovu automaticky
nezaokrouhluje na balení; původní doporučení a použití lze rozbalit.
Po ruční změně nezobrazovat neplatný počet původních balení jako aktuální.
Změna množství vyřízené položky ji vrátí do **K nákupu**, změna poznámky nikoli.

Množství je kladné `Decimal`; nulový nákup řeší odebrání. Povolit českou
desetinnou čárku, g/kg, ml/l a celé ks podle základní jednotky snapshotu.
Uložit množství v této základní jednotce a používat současné konverze.
Automatický převod kg/l/ks mezi sebou ani řízení nákupních balení nepřidávat.

### 3. Přidání existující nebo nové suroviny

**Přidat položku** otevře jeden formulář přímo v seznamu pod hledáním a přepínačem
pohledu: hledaná surovina, množství, jednotka a volitelná poznámka. Po úspěšném
přidání se formulář zavře, zruší hledání, přepne na **K nákupu** a ukáže novou položku. Použít stávající vyhledávací komponentu;
nepřidávat dlouhý obyčejný select. Hledání ignoruje diakritiku a nabízí
aktivní suroviny s jednotkou a kategorií. Po výběru přesunout fokus na množství.

Pod výsledky nabídnout **+ Nová surovina**, bez uvozovek a hledaného názvu.
Přímo ve stejném formuláři předvyplnit název; doplnit základní jednotku a vyhledávatelnou kategorii
přes `CategoryPicker`, včetně jeho založení nové kategorie. Nákupní režim,
velikost balení ani katalogová poznámka nejsou pro tento ruční nákup povinné.
Tlačítko **Vytvořit a přidat** atomicky založí surovinu a řádek seznamu přes
kontexty, bez odchodu do administrace katalogu. Při chybě zachovat vyplněná
pole. Zrušení formuláře nezaloží surovinu; kategorie vytvořená její vlastní
akcí zůstává v katalogu podle současného chování pickeru.

Nová surovina bude dostupná i v receptech. Při kolizi názvu nabídnout
existující surovinu; normalizované podobné názvy jen doporučit, neslučovat
je automaticky. Archivovanou surovinu neobnovovat bez vědomé akce uživatele.

Jedna surovina má v seznamu nejvýše jeden neodebraný řádek. Při opětovném
výběru otevřít úpravu existující položky s její poznámkou a množstvím,
nesčítat nepozorovaně. U odebrané nabídnout obnovení. Také souběžné přidání
musí zabránit duplicitě; chyba nesmí ztratit právě rozepsanou poznámku.

### 4. Uložené seznamy, podklady a tisk

Přehled nabídne aktivní seznamy od poslední změny, hledání podle názvu,
období a počet zbývajících položek. Archivované budou za přepínačem.
Zůstat v sekci **Nákup**, bez přidávání další hlavní položky navigace kuchyně.

V detailu lze rozbalit **Podklady**: kdy vznikl, původní rozsah a vyřazené
recepty, doporučené množství a zdroje podle receptu/jídla/skupiny. Uložit
tyto údaje jako snapshot, takže přežijí přejmenování či archivaci katalogu
i změnu nebo zrušení pobytu. Případné odkazy otevírají dnešní stav a nejsou
potřeba pro samotné zobrazení uložených podkladů.

Vedle podkladů nabídnout **Aktuální výpočet** s původním rozsahem. Otevře
současný nákup; nový seznam vznikne jeho samostatným uložením. První verze
nebude automaticky aktualizovat uložený seznam ani tvrdit, že odpovídá
aktuálnímu menu. Stačí krátké označení **Uložený seznam** a datum vytvoření.

**Tisk** ve výchozím stavu vytiskne položky **K nákupu**, včetně poznámek;
volba **Celý seznam** přidá i vyřízené. Odebrané položky se netisknou.
Zachovat PDF a kompaktní dvě kolony, kategorie, zalamování delších poznámek
a upozornění na neúplné podklady. Tisk pracuje výhradně s uloženými daty,
bez volání `ShoppingList.generate/3` a bez přenosu poznámek do URL.
Upravené množství musí být hlavní hodnota i v PDF. Zachovat escapování textu.

### Data, kontexty a oprávnění

Přidat kontext `Kitchen.ShoppingLists` vedle současného výpočtového
`Kitchen.ShoppingList`; persistenci nemíchat do kalkulace. Navržené tabulky:

| Tabulka | Podstatná data |
| --- | --- |
| `kitchen_shopping_lists` | UUID, název, období, volitelná vazba na rezervaci, snapshot jejího označení, podklady a upozornění, verze formátu snapshotu, token vytvoření, `archived_at`, `lock_version`, časová razítka. |
| `kitchen_shopping_list_items` | UUID, `shopping_list_id`, `ingredient_id`, snapshot názvu/kategorie/základní jednotky a nákupního nastavení, původní spotřeba a doporučený nákup včetně zdrojů, vlastní `quantity`, `notes`, `checked_at`, `deleted_at`, `lock_version`, časová razítka. |

U ručně přidané položky jsou původní výpočtové údaje prázdné; nedoplňovat
falešné zdroje. Snapshot je výslovně serializovaná datová struktura s verzí,
UUID, ISO daty a desetinami jako řetězci, nikoli serializovaný Ecto struct.
Historické snapshoty se při editaci množství či poznámky nemění.

Databáze i changesety vynutí platné UUID vazby, jednotky, délky, období,
kladné množství nebo výslovně chybějící množství u neúplného podkladu.
Vyřízený řádek musí mít množství. Částečný unikátní index na
`(shopping_list_id, ingredient_id) WHERE deleted_at IS NULL` chrání duplicity;
unikátní token chrání opakované vytvoření. Přidat indexy pro přehled aktivních
seznamů a načítání jejich řádků. Fyzické smazání katalogu nesmí kaskádově
smazat seznam. Archivace či přejmenování suroviny nemění snapshot; pro nové
položky se ověřuje aktuální aktivní katalog. Jednotka existující položky
vychází ze snapshotu i při pozdější změně katalogu.

Přidání nové suroviny a položky proběhne v jedné transakci. Všechny mutace
ověří, že položka patří do otevřeného seznamu a že seznam není archivovaný.
Při zápisu se sladí zámek hlavičky s archivací a optimistický zámek řádku;
archivace nesmí závodit s přidáním. Změna řádku aktualizuje čas změny seznamu.
Při konfliktu zobrazit aktuální data, zachovat rozepsaný návrh a umožnit
vědomé opětovné uložení; nepřepsat novější poznámku ani množství.
Checkbox posílá cílový stav, nikoli slepý toggle, aby opakování bylo bezpečné.

Data jsou sdílená mezi současnými adminy, bez nových účtů a veřejných odkazů.
V první verzi se po vlastním zápisu pohled obnoví; ostatní otevřená zařízení
získají změny obnovením stránky. Rozepsané neuložené formuláře při výpadku
označit krátkým stavem; netvrdit, že se uložily. Offline zápisy se nefrontují.

Navržené cesty jsou `/admin/kitchen-shopping/lists`,
`/admin/kitchen-shopping/lists/:id` a `/admin/kitchen-shopping/lists/:id/pdf`.
Přehled a detail obslouží samostatné LiveViews, PDF controller načte uložený
výstup přes kontext. Všechny cesty včetně přímého PDF zachovají stávající
admin PIN ochranu, soukromou cache politiku a chování při nedostupném záznamu.
Současné cesty živého výpočtu a tisku zůstanou kompatibilní.

### Výkon a N+1

Potenciální N+1 vzniká při načítání suroviny/kategorie pro každý řádek,
počítání zbývajících položek pro každý seznam nebo dohledávání zdrojů v PDF.
Navrhuje se hromadné načtení řádků a vazeb, seskupený dotaz pro počty
a vykreslování zdrojů ze snapshotu. Katalog načíst jednou při otevření
formuláře, nikoli při každém překreslení řádku. Zápisy jednotlivých řádků
v transakci jsou odlišná věc od N+1 při čtení.

Přidat kontrolu stálého počtu čtecích dotazů pro malý i větší seznam a stránku
přehledu. Podle AGENTS.md je toto návrh efektivního řešení ke schválení spolu
s plánem před implementací; v tomto dokumentačním PR se SQL ani aplikace nemění.

## Rozhodnutí

| Datum | Rozhodnutí | Potvrzení / zdroj |
| --- | --- | --- |
| 2026-12-17 | Zachovat fungující výpočet a umožnit uložený editovatelný nákup, katalogové i nové suroviny a poznámky po položkách. | Výslovný požadavek uživatele. |
| 2026-12-17 | Jednoduché ovládání a minimum vysvětlujícího textu. | Výslovný požadavek uživatele. |
| 2026-12-17 | Implementovat schválený plán do nového PR. | Výslovné navazující zadání uživatele. |
| 2026-12-17 | Samostatný snapshot, ruční množství, trvalé odškrtnutí, vrácení odebrání a PDF s poznámkami. | Schváleno uživatelem při zadání implementace včetně hromadného načítání. |

## Otevřené otázky

Rozsah doporučených doplňků i hromadného načítání schválil uživatel při zadání
implementace. Průběžná spolupráce bez obnovení a strukturované obchody zůstávají
mimo první verzi.

## Postup realizace

- [x] Před implementací znovu načíst aktuální `main`, AGENTS.md a tento plán;
  promítnout zpětnou vazbu a potvrzený rozsah.
- [x] Přidat migrace, schémata, snapshot serializer a kontext: vytvoření,
  načtení, přehled, bezpečné úpravy, odškrtnutí, odebrání/vrácení a archivaci.
- [x] Zapojit uložení z výpočtu včetně vyřazených receptů, platných odškrtnutí,
  neúplných podkladů a ochrany proti duplicitnímu uložení.
- [x] Přidat přehled a detail do sekce Nákup, kompaktní editaci a hledání.
- [x] Znovupoužít ingredient/category picker a přidat atomické vytvoření
  suroviny s položkou; vyřešit duplicity i souběh.
- [x] Oddělit načtení dat pro uložené PDF od živé kalkulace a sdílet vhodné
  části rendereru. Doplnit poznámky, filtr vyřízených a zalamování.
- [x] Doplnit kontextové, LiveView, PDF a potřebné browser regrese níže.
- [x] Aktualizovat skutečný návod v `docs/features/CATERING.md` a stav plánu.
  Provést předepsané formátování, otevřít implementační PR s limity ověření.
- [ ] Uživatel ověří CI a po nasazení reálný víkendový nákup na telefonu.

## Ověření a podmínky dokončení

1. Z plánu pro více skupin i jednu rezervaci uložit seznam po vyřazení receptu.
   Součty, balení, zdroje a upozornění odpovídají výpočtu. Vyhledávací filtr
   neodebere skryté řádky. Přenese se jen odškrtnutí s platným otiskem.
2. Připravit nákup: část množství snížit, dvě položky odebrat, jednu vrátit,
   přidat existující surovinu a novou surovinu s kategorií, zapsat poznámku.
   Obnovení stránky a otevření druhého přihlášeného zařízení zachová data.
3. Checkbox přežije obnovení, lze jej vrátit, filtr a počty odpovídají.
   Úprava množství vrací položku do nákupu; samotná poznámka nikoli.
4. Změnit recept, porce, katalogový název, kategorii, balení i dostupnost
   pobytu. Uložený seznam a PDF se nezmění; nový živý výpočet změny obsahuje.
   Ruční úpravy nákupu nemění katalog, normy ani zdrojové menu.
5. Ověřit desetinnou čárku, 500 g, 250 ml, celé ks a odmítnutí záporného či
   nulového množství a neslučitelné jednotky. Neúplný řádek zůstane viditelný
   s výzvou k doplnění; uložení neodstraní upozornění na chybějící jídla.
6. Ověřit opakované přidání stejné suroviny, kolizi názvu nové suroviny,
   archivované vazby, dvojklik na vytvoření a úplný rollback při chybě.
7. Testovat dva souběžné editory, duplicitní přidání, odebrání během editace,
   archivaci během zápisu a opakovaný checkbox. Cizí ID řádku ani přímý event
   nesmějí obejít příslušnost k seznamu a validace.
8. PDF obsahuje upravená množství a poznámky s českou diakritikou; dlouhé
   poznámky se zalamují v obou sloupcích bez ořezu. Odebrané se netisknou,
   vyřízené jen podle volby. Testovat více stran, prázdný seznam a neúplnost.
   HTML v poznámce se escapuje. Neautorizované HTML i PDF vyžadují PIN.
9. Ověřit hromadné načítání a regresi původního výpočtu, dočasných checkboxů,
   vyřazování receptů a současného tisku. Na mobilu zkontrolovat ovládání
   jednou rukou, fokus, klávesnici a zavírání formuláře bez ztráty seznamu.

Při implementaci doplnit zejména `shopping_lists_test.exs` a testy nových
LiveViews; rozšířit existující PDF a browser regrese podle skutečné změny.
Lokální testy standardně nespouštět podle AGENTS.md, výsledky CI ověří uživatel.
Tento plán netvrdí, že navržené scénáře již prošly.

## Nasazení a rizika

Implementace přidává dvě tabulky Ecto migrací. Existující seznamy jsou
jen výpočty; není co hromadně migrovat ani odhadovat z prohlížečů. Nové externí
služby, secrets ani konfigurace nejsou potřeba. Nákupní seznam není účtenka,
skladový pohyb ani cenový zdroj; odškrtnutí nesmí zapisovat do finančních
dokladů, nákladových reportů, barového skladu ani mrazáku.

Hlavní rizika jsou záměna živého výpočtu za uložený stav, přepsání poznámek
jiným zařízením a tiché uložení jen filtrované části. Řeší je oddělený detail,
snapshot, kontrola souběhu a výslovná pravidla výběru výše. Krátké UI označení
a dostupné podklady nahradí dlouhé vysvětlující odstavce.
Při návratu ke staré verzi aplikace zachovat nové tabulky; jejich odstranění
by zničilo uložené nákupy. Nasazení implementace vyžaduje uvedenou migraci.

## Dodaná implementace a předání

- Migrace `20261217120000_create_saved_shopping_lists`: dvě tabulky, UUID,
  databázové kontroly, částečná unikátnost suroviny a unikátní token vytvoření.
- `Kitchen.ShoppingLists`: verzované explicitní JSON snapshoty, opakovatelná
  tvorba, serverová kontrola podkladů, transakce, zámek hlavičky proti archivaci
  a optimistický zámek řádku. Hlavička mění čas a verzi při zápisu položky.
- Uložení z živého výpočtu přebírá celý rozsah po vyřazení receptů a pouze
  platné otisky odškrtnutí. Prázdný i neúplný seznam lze uložit.
- Nový přehled a mobilní detail používají existující layout, picker surovin,
  CategoryPicker a komponenty formulářů. Nabízejí vlastní množství a poznámky,
  trvalé vyřízení, odstranění a vrácení, podklady, archivaci i obnovení.
- PDF sdílí existující renderer; uložená varianta nevolá živou kalkulaci,
  poznámky escapuje a zalamuje. Výchozí export vynechává vyřízené a odebrané.
- Hromadné čtení: detail dva SELECTy (hlavička + řádky), přehled jeden dotaz
  se seskupenými počty, PDF po načtení nevykonává další čtení. Katalog se
  načítá při otevření přidávání; po kolizi nové suroviny se nabídka obnoví.
- Doplněné regrese: kontext, skutečný souběh na samostatných DB spojeních,
  LiveView, PIN a PDF, JS token a odškrtnutí, mobilní WebKit včetně PDF poznámek.
  Nová browser regrese je zapojena do stávajícího CI workflow.
- Původní předání ponechalo testy na CI podle zadání. Následný běh CI
  `50092242580` odhalil čtyři pády detailu při kódování Date do URL a jeden
  konflikt archivace, protože při shodném sekundovém čase Ecto vynechalo zápis
  a zvýšení verze hlavičky. URL nyní používá ISO řetězce; zápis hlavičky je
  vynucený i při nezměněném čase. Přibyly regrese obou příčin a stabilní ID filtrů.
- Na navazující žádost o opravu prošlo lokálně všech 22 cílených testů
  `shopping_lists_test.exs`, `shopping_lists_concurrency_test.exs` a
  `shopping_lists_live_test.exs`, včetně PDF a původních pěti selhání.
  Migrace se úspěšně aplikovaly v izolované testovací PostgreSQL 17.
  Mobilní browser scénář v Chromium prošel včetně uloženého PDF; test nyní
  po obnovení čeká na připojení LiveView před změnou filtru.
- Na pinned Erlang/Elixir prošlo formátování a kontrola formátu celého projektu,
  kompilace s `--warnings-as-errors`, původní build assetů, kontroly syntaxe
  JS/Python a `git diff --check`. Celou sadu ani lokální WebKit jsme nespouštěli;
  na nový běh CI nečekáme, jeho výsledky ověří uživatel.
- Po nasazení zbývá ověřit migraci a reálný víkendový nákup na telefonu:
  uložení po vyřazení receptu, obnovení na druhém zařízení, úpravu poznámky,
  konflikt dvou editorů, novou surovinu a PDF s dlouhými poznámkami.


### Následná úprava ovládání po PR #245

- Uživatel upřesnil přidávání pod filtrem, zavření po přidání se zobrazením
  nové položky a úpravy přímo v řádku. Přidávání i úpravy používají společný
  formulář bez modalu; katalog, validace, duplicity a souběhové ochrany zůstávají
  ve stávajícím kontextu. Nové databázové dotazy ani migrace nejsou potřeba.
- Popisek **+ Nová surovina** je prostý text; hledání dál předvyplní název
  nové suroviny. Opakované otevření stejného formuláře zachová rozepsaná pole.
  Rozpracovaná úprava zůstává u řádku i při změně filtru, dokud ji uživatel
  neuloží, nezruší nebo řádek neodebere.
- Doplněné LiveView a mobilní browser regrese pokrývají umístění formulářů,
  popisek, zavření, filtr, duplicitu, fokus a přesun k přidanému řádku.
  Při původním předání nebyly lokální testy této změny spuštěny;
  předchozích 22 prošlých testů se týká opravy v PR #245. CI běh `50100086671`
  následně skončil při kompilaci nového testu: `assert_push_event` vyžaduje vzor,
  proto nyní porovnává předem uložené a připnuté ID místo výrazu `item.id`.
  Po lokální reprodukci a opravě prošlo všech 12 testů `shopping_lists_live_test.exs`.
  Celá sada a mobilní browser scénář této změny zůstávají na CI.
- Ověření následné změny: formátování celého projektu, kompilace s
  `--warnings-as-errors`, build assetů, kontroly syntaxe JS/Python a
  `git diff --check` prošly. Na nový běh CI se nečeká.
