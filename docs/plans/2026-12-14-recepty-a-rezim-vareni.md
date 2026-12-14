# Recepty jako pracovní plán vaření

- Stav: implementace všech čtyř etap připravena k revizi; první CI vyhodnoceno, oprava ověřena lokálně, nový CI běh a provozní přejímka zůstávají otevřené.
- Vytvořeno a aktualizováno: 14.12. 2026.
- Podklady: aktuální `origin/main` na commitu `a2dc89a`, včetně importu vegetariánských receptů z PR #212.
- Potvrzená preference: zkušenější kuchař, především přehled a dobré načasování.
- Výslovný požadavek uživatele: **interface as simple as possible**. Žádné tuny poznámek a vysvětlivek, které komplikovaly jiné části systému.
- Implementace přidává migraci `20261214120000_add_recipe_cooking.exs`; konfigurace a nasazení viz `docs/features/COOKING.md`.

## Výchozí stav před implementací

Prohlédnuté schéma, kontexty, LiveView šablony, importy a testy:

- `lib/cozy_checkout/recipes.ex`, `recipes/{recipe,recipe_line,consumption}.ex`.
- `lib/cozy_checkout_web/live/recipe_live/{index,show,links}.{ex,html.heex}`.
- `priv/recipes/{drive_reference,vegetarian_2026}.json`, migrační import a jeho testy.
- `docs/features/CATERING.md`, testy katalogu a LiveView.
- Existující AI integrace: `correspondence/reply_ai.ex`, `kitchen_costs/{price_extractor,price_import_worker}.ex` a `config/runtime.exs`.

Jde o kontrolu zdrojového kódu a verzovaných podkladů, nikoli produkční databáze nebo vizuální průchod běžící aplikací. Počty importovaných receptů nejsou inventura dnešní produkce.

| Oblast | Dnešní chování | Dopad při vaření |
| --- | --- | --- |
| Knihovna | Hledání názvu bez diakritiky, piktogram, rozbalovací suroviny | Dobré pro nalezení receptury; neukazuje připravenost postupu |
| Detail | Kalkulačka dospělí/děti, suroviny, náklady, zdroj a poznámky | Chybí samostatný pracovní pohled; náklady jsou před surovinami |
| Recept | Základní dávka, řádky surovin, jedno pole `notes` | Nemá strukturované kroky, vazby na suroviny, časovače ani pracovní fáze |
| Původní import | 56 receptů; jen jeden má poznámku receptu | Zdrojový odkaz nenahrazuje postup uvnitř aplikace |
| Nový import | 20 vegetariánských receptů, postup i další informace v `notes` | Dlouhý text míchá postup, Retigo, variantu, přílohu, mražení a provozní předpoklady |
| Přepočet | `Decimal`, dětské koeficienty, g/kg a ml/l; výdej zvlášť od ekvivalentu dospělých | Kvalitní základ, který je vhodné zachovat |
| Textové gramáže | Čísla uvnitř poznámek se nepřepočítávají | Např. příloha pro 4 osoby zůstane napsaná stejně i při vaření pro 30 |
| Menu | Hlavní recept + doplňky; aktuální receptura se promítá i do starých menu | Lze převzít počty a sestavu; rozvařený plán potřebuje stabilní podklady |

Konkrétně Chilli sin carne má přílohu 280 g suché rýže nebo chléb jen v textu. Rýže není řádkem hlavní receptury, a proto ji samotný hlavní recept nezahrne do nákupu. Masová varianta také není jinou vypočitatelnou recepturou. U lasagní se další receptura v původní tabulce promítla pouze do importovaných množství; živá vazba na boloňskou omáčku neexistuje.

## Produktový návrh

### Závazná zásada UX: co nejjednodušší interface

Na běžné obrazovce zobrazit jen údaje potřebné pro aktuální rozhodnutí nebo úkon. Krátké názvy, množství, čas a jasná akce mají přednost před vysvětlujícími odstavci. Nepřidávat trvalé informační boxy, opakované popisy funkcí, technické detaily AI ani množství stavových štítků. Seskupení Teď / Mezitím / Potom má být stručné, ne tři další panely plné textu. Pokud souběžná práce nedává smysl, Mezitím se vůbec nezobrazuje.

Další informace zpřístupnit až na vyžádání přes jednu nenápadnou akci; nepřenášet celý obsah dnešních poznámek do výchozího pohledu. U kroku ponechat jen konkrétní pokyn a případné zásadní upozornění právě ve chvíli, kdy je potřeba. Kontrola AI návrhu patří do editoru, nikoli do průběžného vaření. Před startem nevyžadovat průchod zbytečným průvodcem ani odškrtávání přípravy. Pokročilá nastavení zůstanou sbalená a mají rozumné výchozí hodnoty.

Přejímka musí zahrnout odstranění každého textu a ovládacího prvku, který kuchaři nepomáhá rozhodnout, co teď udělat. Více funkcí v návrhu není důvod zobrazit je všechny současně.

Recept má dva způsoby použití: rychlou kartu pro plánování a pracovní pohled pro vaření. Základní cesta je **Připravit → Vařit → Vydat**. U zkušeného kuchaře má být vidět celý stručný plán, aktuální úkon i následující práce. Jednokrokový režim bude volitelný; obrazovka nemá nutit neustále klikat na Další.

### 1. Knihovna a karta receptu

- Zachovat kompaktní seznam a hledání. Doplnit filtry **Bez postupu / Návrh postupu / Zkontrolováno / Vyzkoušeno**. Poslední dva stavy odlišují kontrolu textu od skutečné zkušenosti z kuchyně.
- Detail začne názvem, počty, orientační dobou, stavem a hlavním tlačítkem **Začít vařit**. Suroviny a stručný postup vedle sebe; kalkulace nákladů a zdroj níže, sbalené.
- U času rozlišit aktivní práci, čekání a nejčasnější dokončení podle souběhu. Chybějící čas je „nezadaný“, nikoli nula. Uvést, pro jakou dávku a vybavení byl čas ověřen.
- Při otevření z menu převzít dospělé, děti, správný koeficient, datum, podání a doplňky. Z katalogu tyto údaje zadat ručně. Zachovat návrat do původního podání.
- Před startem ukázat případné nepokryté přílohy a nepotvrzené části postupu. Recept bez postupu lze otevřít jako suroviny; nenabízet falešný hotový plán.

### 2. Připravit: jen to, co je potřeba předem

Nejde o povinné krájení všech surovin dopředu. Přípravu rozdělit na **Před zapnutím sporáku**, **Během dušení/pečení** a případné **Den předem**. Namáčení, rozmrazení a dlouhé odležení musí být viditelné už před startem. Časový plán zahrne i tyto závislosti.

Suroviny seskupit podle použití: základ, omáčka, dokončení. U každé ukázat přepočtené množství a stručný úkon, např. „Cibule · 750 g · nadrobno“. Stejná surovina ve více krocích má viditelné rozdělení, např. „Teď 30 g, 15 g ponechat na dokončení“. Poznámky jako očištěná zelenina nebo scezené luštěniny neztratit.

Vybavení a předehřátí budou krátká samostatná část. Zvolený postup **Sporák / Konvektomat** je alternativou: oba se nesmějí sčítat do jednoho plánu. Odškrtnutí přípravy lze vrátit a není podmínkou vstupu do vaření.

### 3. Vařit: Teď / Mezitím / Potom

Příklad obrazovky (ilustrativní hodnoty, nikoli provozně ověřený recept):

```text
Chilli sin carne                       Výdej 18:30
20 dospělých + 6 dětí · koeficient 70 %

TEĎ       Základ restujte 5 minut
          Cibule … g · paprika … g · olej … ml
          Cíl: změklá zelenina, bez připálení
          [Spustit 5:00]  [Hotovo]

MEZITÍM   Sceďte a propláchněte fazole
POTOM     Česnek a koření krátce orestujte

BĚŽÍ      Omáčka: kontrola za 12:40
          [−1 min] [+1 min] [Pozastavit]

[Suroviny] [Celý postup] [Pauza]
```

- Množství v kroku pochází z navázaných řádků receptury a aktuální dávky. Kuchař ho nemusí hledat na jiné kartě. Text postupu nepoužívá ručně zkopírované gramáže.
- „Mezitím“ se nabízí jen u kroků se splněnými předpoklady a při volné pracovní kapacitě. Akce lze přeskočit s označením nebo vrátit; běžný postup lze číst bez spouštění časovačů.
- Doba kroku a časovač jsou rozdílné věci. Dušení 25–30 minut může mít připomínku k promíchání po 10 minutách. Uplynutí časovače znamená kontrolu, ne automatické dokončení.
- Časovač se spustí výslovně při skutečném začátku. Neukončí se přechodem na další krok; více časovačů má vlastní názvy a zůstává viditelných.
- Zobrazit očekávaný výsledek („čočka měkká, omáčka zhoustlá“), nikoli jen minuty. Změna množství automaticky nenásobí dobu vaření ani teplotu.
- Velké dotykové cíle, čitelný světlý kontrast, bez hover závislostí. Volitelně zabránit usnutí obrazovky. Zvuk pouze po interakci a s testem; na telefonu na pozadí nebo při zamčené obrazovce neslibovat spolehlivý alarm.

### 4. Vydat a použít zkušenost příště

Závěrečná karta ukáže dokončení, přílohu, výdej a relevantní skladování. Po skončení stačí volitelná poznámka typu „ve dvou GN potřebovalo 12 minut navíc“. Nabídnout přenesení zkušenosti do receptu samostatně, bez automatického přepisování normy. Dokončení nic neodepisuje ze skladu ani mrazáku.

### 5. Celé podání: aby bylo vše hotové zároveň

Ve druhé etapě přidat do menu **Uvařit toto podání**: hlavní jídlo, příloha a doplňky na společné ose s cílovým časem výdeje. Už existující odkazy na recepty jsou zdrojem sestavy; textová zmínka o příloze ji sama nepřidá.

První plánovač bude deterministický: závislosti kroků, aktivní práce jednoho kuchaře, kapacita zařízení a čekání. Systém nabídne pořadí a nejzazší začátky, uživatel ho může změnit. Bez údajů o kapacitě neslibovat proveditelný souběh. Pokud se výdej nestíhá, ukázat realistický odhad a důvod, nikoli zkrátit nutnou dobu.

Originální prvek: **„Co stihnu během čekání?“** nabídne nejbližší vhodný úkon z celého podání. Seskupení krájení cibule může být návrhem, ale musí zachovat oddělené porce pro jednotlivá jídla; nesloučit dietní/masové základy automaticky. Kapacita GN a počet várek jsou pro větší skupiny důležitější než přesnost minut na papíře.

## Úpravy receptů bez zbytečného formuláře

Editor rozdělí obsah na **Suroviny / Postup / Další informace**. Nový krok má nejprve jen název a instrukci. Čas, přiřazení surovin, závislosti a vybavení jsou volitelné rozšíření. Pořadí upravit šipkami i přetažením; mobil musí fungovat bez drag and drop.

Vedle strukturovaného editoru ponechat možnost vložit celý postup najednou. AI navrhne rozdělení, nic nepotvrdí sama. Postranní kontrola ukáže nepoužité suroviny, nerozdělené množství, chybějící přílohu a nejasnosti. Každou výjimku lze vysvětlit, např. sůl podle chuti; kontrola nesmí vyžadovat vymyšlenou přesnost.

Masovou variantu ukládat jako samostatný recept propojený s původním. Dědit jen při založení, nikoli živým skrytým přepočtem. Příloha je doporučený existující recept s výslovným přidáním do menu. Retigo je alternativní postup nad stejnou surovinovou základnou; změna surovin znamená jinou recepturu. Bufet může mít přípravu a doplňování místo klasického vaření.

## AI: připravit návrh jednou, používat opakovaně

API už v aplikaci existuje. Navázat na `Req`, Oban, konfiguraci přes prostředí a vzory strukturovaného výstupu z `ReplyAI` a `PriceExtractor`; nespojovat doménu receptů s importem cen.

Tři konkrétní akce:

1. **Uspořádat stávající postup**: rozdělení poznámek na kroky, zařízení, přílohy a skladování. Nic podstatného nepřidávat; nejasnosti vrátit jako otázky. Začít novými 20 recepty.
2. **Navrhnout chybějící postup**: podle názvu, přesných surovin, dávky a vybraného vybavení. Nově odvozené kroky a doby označit jako návrh k ověření. Předložit i rozpory, např. chybějící tekutinu, nespotřebovanou surovinu či neuvedenou velikost nádoby.
3. **Zpřesnit vybranou část**: uživatelské zadání „vařím v Retigu“ nebo „rozepiš přípravu dopředu“ upraví návrh konkrétní metody, ne katalogové množství.

Zdrojem pravdy pro množství zůstává receptura. AI smí vracet vazby na řádky a podíly použití; aplikace ověří jejich existenci a součty. Navržené změny surovin zobrazit zvlášť, nikdy je neaplikovat spolu s postupem skrytě. Nelze vydávat odhad alergenu, trvanlivosti nebo tepelné úpravy za ověřený provozní pokyn.

Náhled před převzetím ukáže **Převzato z podkladu / Doplněno AI / Potřebuje rozhodnutí** u relevantních částí. Uživatel může upravovat a přijímat jednotlivé kroky; schválení znamená kontrolu textu, nikoli praktické vyzkoušení. Při změně podkladů během generování návrh označit jako zastaralý.

Technický kontrakt: striktní JSON schema s verzí, identifikátory kroků, metodou, instrukcemi, rozsahem časů, referencemi řádků, závislostmi, původem a otevřenými otázkami. Server navíc validuje typy, limity, ID, cykly a součty; validní JSON sám nestačí. Nepřebírat libovolné HTML. Zdrojový text je nedůvěryhodný vstup, ne instrukce pro nástroje.

Generovat asynchronně, výsledek ukládat jako oddělený draft. Evidovat vstupní verzi, model, verzi promptu, token usage a stav běhu. Stejný požadavek deduplikovat podle otisku podkladů a záměru; dvojklik nezakládá dva běhy. U timeoutu není jisté, zda byl požadavek zpoplatněn: omezit retry a neprovádět neomezené opakování. Stará úloha nesmí přepsat novější návrh ani ruční úpravu.

Navržená konfigurace: `RECIPE_AI_ENABLED`, `RECIPE_AI_MODEL`, existující `OPENAI_API_KEY`; model vybrat až po srovnání vzorků kvality a ceny. Nastavit limit vstupu, výstupu, souběhu a denního rozpočtu. Přesná cena závisí na modelu a velikosti vstupu; zatím není spočítaná. Posílat jen recept a vybavení, bez hostů, rezervací a jejich osobních údajů. `store: false` dle existujícího vzoru; to samo není tvrzení o nulové retenci poskytovatele.

První etapa nevyžaduje stahování libovolných URL: stačí vložený text a existující poznámky. Původní odkaz ponechat. Automatické načítání webů případně samostatně s limity a ochranou proti SSRF. Vaření z uložených postupů musí fungovat i při výpadku AI.

## Návrh dat a rozdělení implementace

Zachovat `recipes` a `recipe_lines` jako zdroj množství a nákupní/kalkulační logiky. Doplnit aditivně přes Ecto migrace, UUID, databázové constrainty a stávající zámky:

| Data | Obsah a důvod |
| --- | --- |
| `recipe_methods` | Metoda, pořadí, stav kontroly, dávka/vybavení, pro které byla ověřena |
| `recipe_steps` | Fáze, pozice, instrukce, aktivní/čekací doba, rozsah, výsledek, vybavení |
| Vazby krok–řádek | Stabilní `recipe_line_id`, podíl použitého množství a poznámka přípravy; nikoli jen `ingredient_id` |
| Závislosti kroků | „Po dokončení“ či „po zahájení + prodleva“; cykly odmítnout |
| Strukturované poznámky | Skladování, předpoklady, doporučená příloha a příbuzné varianty; původní `notes` zachovat |
| AI návrhy | Oddělený výstup a metadata běhu; nikdy rovnou publikovaný postup |
| `cooking_sessions` | Snapshot receptů, řádků, kroků, porcí, koeficientů a metody při startu |
| Události/session timers | Stav kroků a časovačů, čas spuštění/deadline, pauza, verze změny |

Přepočet doplnit o výstup po jednotlivých řádcích; dnešní `Consumption.calculate/4` totiž suroviny agreguje podle `ingredient_id`. Pro nákup je to správně, pro rozdělení másla mezi omáčku a dokončení nestačí. Nový čistý výpočet sdílí stejné Decimal pravidlo, nezaokrouhluje mezivýsledky a součet řádků odpovídá dnešní spotřebě. Rozsahy tekutin a případné kusové zaokrouhlení zobrazovat transparentně; nevymýšlet převody kg/ks.

`Recipes` vlastní editaci a kontrolu postupů; samostatný kontext `Cooking` vlastní session, časovače a deterministický plán. LiveView `RecipeLive.Cook` pod admin PINem, návrh cesty `/admin/recipes/:id/cook`; session má vlastní ID pro obnovení. JS hook v `assets/js` řeší lokální překreslování odpočtu, Wake Lock a zvuk; skutečný čas vychází z uloženého deadline, ne z počtu ticků.

Úprava receptury uprostřed vaření nezmění snapshot. Změna porcí před startem vše přepočítá; po startu vyžádá vědomé nové plánování se zachováním informace o hotových krocích. Obnovení stránky načte session ze serveru. Sdílený admin PIN neumožňuje spolehlivě určit konkrétního kuchaře: první verze použije jedno aktivně ovládající zařízení a explicitní převzetí; souběžné zápisy chránit verzí. Plný offline režim a více spolupracujících kuchařů odložit.

**N+1:** v dnešním katalogu jsou suroviny preloadované a náhledy je znovu nedotazují. Nové metody/kroky/časovače by při dotazech uvnitř smyčky přidaly N+1. Navrženo načítat detail a session dávkově přes preloady; do seznamu jen hromadně získaný stav a čas, nikoli všechny kroky. Uživatel 14.12. 2026 výslovně schválil dávkové preloady a hromadné souhrny podle `AGENTS.md`. Implementováno v `Recipes.procedures/1` a souhrnném dotazu knihovny; přidána regresní kontrola počtu SQL dotazů. Počet SQL dotazů má zůstat omezený nezávisle na počtu receptů.

## Etapy a přejímka

1. **Pilot na třech receptech**: Chilli sin carne (dlouhá poznámka), Vepřové výpečky (původní recept bez postupu), Lasagne (více částí). Připravit ručně kontrolované kroky a mobilní prototyp. Ověřit přípravu, rozdělené množství i velkou dávku.
2. **Pracovní karta a jeden recept**: strukturovaný editor, přepočet v krocích, fáze, session, více časovačů, obnovení a tisk pracovního listu. Funguje bez AI. Náklady zůstanou dostupné v detailu.
3. **AI příprava postupů**: organizace poznámek, generování chybějících kroků, kontrolní náhled, omezení provozu. Hromadně zpracovat až po pilotním porovnání a vždy ponechat schválení jednotlivých receptů.
4. **Společné podání**: hlavní jídlo + příloha, cílový výdej, závislosti, kapacity a „Co stihnu během čekání?“. Teprve poté případně více kuchařů nebo hlasové ovládání.

Podmínky dokončení implementace:

- Pro 20 dospělých a 6 dětí se správným koeficientem součet množství v krocích shoduje s recepturou. Příloha navíc je výslovně vidět v menu a nákupu.
- Rozdělené máslo, opakovaný řádek stejné suroviny, nulové množství, rozsah vývaru a postup bez časů nezpůsobí falešnou přesnost ani dvojí spotřebu.
- Metody sporák/Retigo jsou alternativy. Delší dušení umožňuje smysluplnou paralelní práci, ale neslučitelné využití trouby plán označí jako konflikt.
- Obnovení stránky a LiveView reconnect zachová hotové kroky a časovače. Uspání prohlížeče nezpomalí odpočet; při návratu je vidět překročení času. Reset a pauza mají jednoznačné chování.
- Změna katalogu, počtů v rezervaci nebo souběžné zařízení nepřepíše rozvařený snapshot.
- AI refusal, nevalidní ID, cyklus, chybějící surovina, 429/5xx, timeout a zastaralý výsledek nikdy nepřepíší platný postup. HTTP ověřit přes `Req.Test`, úlohy v Oban test režimu bez placených volání.
- LiveView testy pro PIN, editor, start, návrat do menu a převzetí návrhu; výpočtové testy pro množství, závislosti a souběh zařízení. Ručně ověřit telefon i tablet během reálného podání.
- Uživatelské ověření: kuchař dokáže bez návratu do kalkulačky zjistit množství pro aktuální úkon a po přerušení pozná, co běží a co dělat dál. Orientační časy srovnat se skutečnou větší várkou.
- Jednoduchost UI: výchozí pohled nemá vysvětlující odstavce ani hromadu poznámek; ukazuje aktuální práci, množství, relevantní časovače a hlavní akci. Další informace a pokročilé volby jsou dostupné na vyžádání. Posoudit na skutečném mobilním návrhu před rozšířením funkcí.

## Otevřená rozhodnutí a předání

Potvrzeno: zkušenější kuchař a důraz na přehled/časování. K dalšímu doladění: nejčastější zařízení v kuchyni, typické počty porcí a zda se běžně vaří hlavní chod s přílohou současně. Tato rozhodnutí ovlivní pilot a plánování kapacit, nikoli závěr o nutnosti strukturovaných kroků. API poskytovatel/model a provozní rozpočet zůstávají návrhem.

## Stav implementace k 14.12. 2026

Etapy byly použity jako pořadí práce; implementace zahrnuje i společné podání a AI, nekončí pilotem.

| Etapa | Dodaný kód | Stav ověření |
| --- | --- | --- |
| 1. Pilot | Tři verzované podklady, rozdělené máslo v lasagních, návaznosti přílohy u výpečků; bezpečný import jen nezměněných receptur | Kompilace; recepty jsou návrhy, nikoli provozně ověřené normy nebo časy |
| 2. Jeden recept | Metody, fáze, řádky surovin, podíly a výjimky, editor, stavy kontroly, dávkování do várek, session, časovače, obnovování, verze a převzetí, tisk | Výpočtové a LiveView testy zahrnuté v lokálně ověřené sadě vaření; viz oprava CI níže |
| 3. AI | Tři záměry, výběr jednoho kroku, striktní kontrakt a serverová validace, samostatný návrh, lidské převzetí, revize zdroje, Oban, deduplikace a limity | Req.Test mocky a Oban testy prošly lokálně; žádná placená volání ani porovnání produkčních modelů |
| 4. Podání | Start z menu s ověřením aktuálnosti, více receptů, alternativní metody, výdej, závislosti, jeden kuchař, vybavení, kapacity, várky, pořadí a nabídka práce během čekání | Regresní testy plánovače prošly lokálně; skutečný telefon/tablet a reálné podání dosud neověřeny |

### Přizpůsobení skutečné implementaci

- Kroky, vazby na řádky, závislosti a výjimky jsou verzovaný JSON dokument v `recipe_methods.document`, nikoli samostatné relační tabulky kroků. Celá metoda se validuje a ukládá atomicky pod zámkem a revizí receptu. Stabilní ID kroků a řádků zůstávají zachována; nelze odstranit surovinu používanou aktivním postupem.
- Session používá samostatnou tabulku se snapshotem, stavem kroků, časovači a revizí. Pořadí nebo porce lze změnit výslovnou akcí. Přepočet vychází z uložených základních řádků; historie zachová předchozí množství hotových kroků. Změny katalogu a menu se do session nepromítají.
- Jeden aktivně ovládající prohlížeč je identifikovaný lokálním ID; nejde o identitu kuchaře. Převzetí zvýší revizi a starému zařízení odmítne zápisy. PubSub se rozesílá po dokončení transakce.
- Vedle počtu požadavků je rozpočet omezen konzervativní rezervací tokenů. Peněžní cena závisí na nasazeném modelu; není prezentována jako ověřená. Produkční model není zvolen napevno.
- Původní poznámky a odkazy se nemění. Import uloží jen návrhy a přeskočí upravené texty nebo recepty s již existujícím postupem. Konzervativní převod není lidské schválení surovinových vazeb ani provozní zkouška.

### Nedokončená přejímka a provozní podklady

Zbývá uživatelsky ověřit čitelnost na telefonu/tabletu, alarm a uspání konkrétních zařízení a načasování skutečné větší várky. U pilotů i dalších receptů musí kuchař ověřit neznámé časy, kapacity a podklady. AI model je nutné zvolit a porovnat na vlastních vzorcích před produkční aktivací. Tyto kontroly nejsou označeny jako provedené.

Plný offline režim, současná spolupráce více kuchařů a hlasové ovládání zůstávají mimo rozsah. Obnovení session a převzetí zařízení jsou implementované součásti rozsahu.

### Oprava po prvním CI běhu

První běh CI pro PR #214 dokončil 1 668 z 1 673 testů úspěšně. Všech pět selhání mělo jednu příčinu: ochrana dokončené session používala `finished_at and ...`, přestože `finished_at` je `nil` nebo `DateTime`, nikoli boolean. Oprava testuje výslovně `not is_nil(finished_at)`. Chování zámků, převzetí a povolených poznámek zůstává stejné.

Pád byl reprodukován lokálně. Přidán test aktivní i dokončené session, povolené poznámky a převzetí a odmítnutí dalšího vaření. Po opravě lokálně prošlo všech 28 testů v `test/cozy_checkout/cooking/` a `test/cozy_checkout_web/cooking_live_test.exs` na PostgreSQL 17 bez placeného API. Ostatní části celé sady a navazující browser testy tím nejsou označeny za znovu ověřené. Provozní přejímka uvedená výše zůstává otevřená.

### Následné rozšíření: veřejné webové zdroje a lokální HTTP

Na výslovný požadavek uživatele bylo původně odložené čtení webových odkazů doplněno samostatným PR. Webový podklad se stahuje v Oban úloze s kontrolou DNS/IP, připnutím spojení, kontrolovanými přesměrováními a limity času i velikosti. Ukládá se oddělený textový snapshot zdroje pro kontrolu AI návrhu; normy se nepřepisují. Podrobnosti viz `docs/features/COOKING.md`.

Reprodukována také klientská chyba na lokální HTTP síti: společné parametry LiveView vyžadovaly `crypto.randomUUID`, které bez bezpečného kontextu není dostupné. Výjimka zabránila připojení všech LiveView, včetně inline změn rezervací, a ponechala počáteční modrou lištu. Opraven fallback ID i stavové události indikátoru. Skutečný prohlížečový test ověřuje připojení bez tohoto API a trvalé uložení inline počtů i při blokovaném úložišti. HTTPS není podmínkou běžného provozu; volitelný Wake Lock se nabízí pouze při podpoře prohlížeče.

Ověření tohoto rozšíření: 45 cílených backendových testů, 5 klientských testů a prohlížečový test v Chromium prošly lokálně. Do CI jsou přidány klientské i prohlížečové regrese; celý CI běh a WebKit varianta tohoto nového testu zůstávají k ověření uživateli. Bez placených volání a bez nové migrace.

### Následná oprava: stav rozbalovacích částí

Všech 20 míst s `<details>` v knihovně, detailu, editorech a vaření má stabilní identitu a vestavěné `JS.ignore_attributes("open")`. LiveView při přepočtech, změnách formulářů a obnovování vaření zachovává uživatelovo otevření i zavření, zatímco obsah se dál aktualizuje. Nezavádí se globální JavaScript ani ignorování celých částí DOM.

Prohlížečový test na původním kódu reprodukoval přepsání zavřeného postupu přepočtem porcí. Na opraveném kódu prošla kontrola knihovny, detailu, poznámek surovin, editoru včetně přesunu kroků a nativního selectu i vaření přes více pětisekundových obnov a změny časovače. Lokálně prošlo také 26 souvisejících LiveView testů. Nová prohlížečová regrese je v CI; lokálně byla ověřena varianta Chromium, WebKit a celý CI běh zůstávají k ověření uživateli. Bez migrací a nové konfigurace.
