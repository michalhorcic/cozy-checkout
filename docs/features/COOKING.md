# Recepty a režim vaření

## Použití

Knihovna filtruje Bez postupu / Návrh / Zkontrolováno / Vyzkoušeno. Detail zachovává kalkulačku a suroviny, náklady a zdroj jsou sbalené. Postup se upravuje odděleně od norem surovin. Kroky lze přesouvat šipkami nebo přetažením; pokročilá pole se zobrazí na vyžádání.

Metody Sporák a Konvektomat jsou alternativy nad stejnými řádky. Varianta je nový samostatný recept, včetně jednorázově zkopírovaných postupů a přemapovaných řádků; další změny se nedědí. Doporučená příloha se do menu a nákupu dostane až výslovným přidáním. Založení varianty ji samo nenahradí v existujícím menu.

Začít vařit otevře výběr dávky a metody. Z menu použijte Uvařit toto podání; počty a koeficient se převezmou podle druhu jídla. Čas výdeje se převádí z místního času prohlížeče na UTC s offsetem platným pro zadané datum. Start odmítne mezitím změněné menu nebo počty a podání bez platných postupů. Nepokryté textové doplňky zůstanou viditelné jako upozornění; textová příloha se sama nestane surovinovou normou.

Pracovní pohled má fáze Připravit / Vařit / Vydat. Přípravu lze vrátit nebo přeskočit. Množství pochází ze stabilního řádku receptury, nikoli z čísel napsaných do pokynu. Podíly souhrnně nesmějí přesáhnout 1; nerozdělené množství lze vysvětlit výjimkou. Podkladové poznámky zůstávají dostupné. Čas a teplota se automaticky nenásobí počtem porcí. Nulová dávka nevytvoří spotřebu.

Původní rozsah typu „600–750 ml vývaru“ se rozpozná jen při přesné shodě dolní hodnoty a jednotky s normou. Obě hranice se přepočtou a zobrazí u kroku; norma pro nákup a náklady zůstává původní. Žádné převody kg/ks ani zaokrouhlování kusů se nevymýšlejí.

Krok se dokončuje nebo přeskakuje ručně. Uplynutí časovače pouze připomíná kontrolu. Každý časovač má vlastní deadline; pokračuje po dokončení kroku, lze ho upravit o minutu, pozastavit nebo zrušit. Opakovaný start běžícího časovače ho neresetuje. Pauza session zmrazí běžící časovače a aktivní práci; pokračování posune jejich časy o délku pauzy. Dokončení celého vaření ukončí jeho časovače. Tlačítko Teď čeká umožní uvolnit pracovní kapacitu také u kroku bez zadané aktivní doby; zařízení zůstává obsazené do dokončení kroku.

Hotový postup lze číst bez spouštění časovačů. Volitelný režim jednoho kroku nemění uložený plán. Tisk obsahuje celý pracovní plán a přepočtené suroviny. Zkušenost po vaření se ukládá k session; do zvoleného receptu ji přenese až samostatná akce. Dokončení neodepisuje sklad ani mrazák.

## Plán podání

Deterministický plán respektuje dokončení / zahájení s prodlevou, jednoho kuchaře a současné obsazení vybavení. Chybějící časy a kapacity jsou výslovně neznámé, nikoli ověřená nula. Neznámé vybavení se plánuje konzervativně jako jediný slot. Doba zařízení zahrnuje aktivní práci i čekání; kuchař může během čekání pracovat jinde.

Kapacita metody v dospělých ekvivalentních porcích na várku rozdělí velkou dávku na samostatné várky s vlastními závislostmi a přesnými množstvími, včetně menší poslední várky. Trvání se opakuje za každou várku, nikoli násobí teplota. Počet současných dávek zařízení se zadává při startu. Nezadanou kapacitu nelze považovat za provozně ověřené plánování GN.

Teď / Mezitím / Potom ukazuje skutečný stav. Co stihnu během čekání nabídne pouze dostupné úkony se známou aktivní dobou, které se vejdou před nejbližší kontrolu nebo konec čekání. Systém automaticky neslučuje dietní a masové základy. Pořadí lze změnit v celém plánu; závislosti a kapacity mají přednost. Odhad zbývající práce používá skutečná zahájení a hotové kroky, nikoli plný původní čas znovu.

## Session a souběh

Session obsahuje neměnný základ receptur, řádků, koeficientu a zvolených metod. Její URL `/admin/cooking/:session_id` umožňuje návrat. Rozvařené plány jsou dostupné také před startem dalšího vaření. Změna katalogu, rezervace nebo menu snapshot nepřepíše. Výslovné přeplánování používá základní množství ze snapshotu a zachová stavy i historii zahájených a dokončených množství. Nelze odstranit várku s běžící prací nebo časovačem; nejprve ji dokončete nebo časovač zrušte.

Zápisy vyžadují aktuální revizi a ovládající zařízení. Jiné zařízení může číst a výslovně převzít ovládání. ID zařízení je uloženo v sessionStorage prohlížeče; při blokovaném úložišti zůstává stejné alespoň po dobu otevřené stránky. Vytvoření ID funguje i na běžném HTTP bez `crypto.randomUUID`; nejde o osobní účet ani náhradu PINu. Sdílený admin PIN nadále chrání všechny receptové, pracovní i tiskové cesty. Neexistuje režim spolupráce více kuchařů ani plný offline provoz.

Odpočet se počítá z deadline, nezávisí na počtu tiků prohlížeče. Wake Lock je volitelný a tlačítko se nabízí jen v podporovaném prohlížeči. Běžné vaření, časovače, inline úpravy a websocketové spojení fungují v lokální síti po HTTP bez HTTPS. Zvuk se aktivuje a otestuje po interakci. Prohlížeč na pozadí nebo zamčený telefon neposkytuje spolehlivý alarm; tato funkce neslibuje notifikace mimo aktivní stránku.

## Nasazení a převod podkladů

1. Spusťte standardní Ecto migrace včetně `20261214120000_add_recipe_cooking.exs`. Přidávají se pouze tabulky a sloupce; stávající normy, náklady, nákupy ani mrazák se nepřepisují.
2. Sestavte standardní frontendové assety.
3. Volitelný bezpečný převod: `mix recipes.import_procedures`. V release lze zavolat postupně `CozyCheckout.Recipes.PilotProcedures.import()` a `CozyCheckout.Recipes.LegacyProcedures.import()` přes standardní release eval v běžícím prostředí s dostupným Repo.
4. Zkontrolujte návrhy v editoru a vyplňte chybějící surovinové vazby, časy a kapacity. Zkontrolováno označuje kontrolu textu, Vyzkoušeno zkušenost v kuchyni.

Import je idempotentní. Piloty mají navíc přesnou kontrolu původních řádků a poznámek. Obecný převod 20 vegetariánských podkladů kopíruje zdrojové odstavce Sporák / Konvektomat do oddělených návrhů. Původní poznámky vždy zachová, existující metody a upravené poznámky přeskočí. Nedoplňuje skrytě suroviny ani přílohy a nepotvrzuje provozní použitelnost zdroje. Převod zvýší revizi receptu, takže souběžný editor nebo AI nemůže uložit starý podklad.

## AI

Vaření a editace uložených postupů fungují bez API. AI je standardně vypnutá. Pro aktivaci nastavte:

| Proměnná | Výchozí hodnota / význam |
| --- | --- |
| `RECIPE_AI_ENABLED` | `false` |
| `OPENAI_API_KEY` | Existující klíč, pouze na serveru |
| `RECIPE_AI_MODEL` | Povinný při aktivaci; bez vynuceného produkčního modelu |
| `RECIPE_AI_DAILY_RUNS` | `20`, včetně explicitních opakování |
| `RECIPE_AI_MAX_PENDING` | `3`, součet čekajících a běžících požadavků |
| `RECIPE_AI_DAILY_TOKEN_BUDGET` | `960000`, konzervativní rezervace 48 000 tokenů na běh |

Oban má frontu `recipe_ai: 1`. Vstup je omezen 40 000 bajty a zadání 2 000 bajty, výstup 8 000 tokeny a 80 000 bajty JSON. Rezervace počítá se vstupem až 40 000 tokenů a 8 000 výstupními tokeny; denní limit hlídá databázový advisory lock. Cena v penězích závisí na zvoleném modelu. Před produkční aktivací porovnejte kvalitu a cenu vlastních vzorků; implementace nepoužila placená volání.

Tři akce: uspořádat poznámky, doplnit chybějící postup, zpřesnit metodu nebo označený krok. Ostatní kroky musí při zpřesnění jednoho kroku zůstat stejné; kontroluje to server. Výsledek se uloží jako samostatný návrh s revizí podkladu, modelem, verzí promptu a usage. Přijetí je ruční a lze před ním upravit či odebrat jednotlivé kroky. Návrhy změn surovin mají vlastní oddělený výstup a nikdy se neaplikují do normy při převzetí postupu.

HTTP používá Req bez automatických retry; Oban má jediný pokus. Timeout může být zpoplatněn, proto má nové volání samostatnou výslovnou akci a podléhá limitům i deduplikaci. Refusal, nevalidní ID, cykly, přebytečné podíly, 429/5xx a změna podkladů nevymění platný postup. Nedokončený běh se při obnovení výsledků po třech minutách označí za neúspěšný. API dostává pouze recept a vybavení, žádné hosty nebo rezervace, `store: false`; to není tvrzení o retenci poskytovatele.

## Postup z webového odkazu

V editoru **Postup → AI návrh** je pole **Odkaz na recept**. Pokud má recept uložený webový zdroj, odkaz se předvyplní; lze vložit jinou adresu. Vyberte uspořádání podkladu nebo doplnění postupu a stiskněte **Navrhnout**. Stránku načte úloha Oban na pozadí a předá její text AI. Formulář na stahování ani generování nečeká. Výsledek se v editoru oznámí přes PubSub; automaticky se nepřebírá ani nepřepíše rozpracovanou editaci.

Čtečka přednostně používá `Recipe` ve strukturovaných datech JSON-LD, včetně sekcí a kroků. Jinak získá viditelný text článku nebo hlavního obsahu. Skripty, navigaci a formuláře neprovádí. V detailu návrhu lze rozbalit **Podklad z webu** s přesným textem a výslednou adresou; ukládá se také otisk a čas načtení. Normy aplikace mají přednost před množstvími na webu. Převzetí postupu nadále vyžaduje kontrolu; zdrojový text ani původní poznámky se automaticky nepřepisují.

Bez další konfigurace fungují veřejné HTTP/HTTPS adresy na standardních portech. Soukromé, lokální, rezervované, metadata a tunelované IP adresy jsou odmítnuté. Všechny výsledky DNS se kontrolují, HTTP spojení se připne ke zkontrolované IP a zachová původní Host i TLS hostname s ověřením certifikátu. Každé přesměrování se kontroluje znovu. Do požadavku se neposílá API klíč, přihlašovací údaje ani cookies. Server čte veřejné zdroje, nikoli vlastní intranet.

Limity: URL 2 048 bajtů, odpověď 1 MB načítaná s průběžnou kontrolou velikosti, nejvýše tři přesměrování, celkem nejvýše 15 sekund pro web, extrahovaný text nejvýše 24 000 bajtů. Nadále platí limit 40 000 bajtů celého AI podkladu a denní limity běhů i tokenů. Neúspěšné načtení nespustí placené volání. PDF, komprimovaná odpověď navzdory požadovanému `identity`, neplatné UTF-8 a obsah dostupný až po přihlášení či spuštění JavaScriptu vyžadují ruční vložení postupu. Čtečka neobchází ochrany webu.

### HTTP a indikace načítání

Společné připojovací parametry LiveView nesmí záviset na HTTPS API. ID zařízení používá dostupné Web Crypto API a má funkční zálohu i pro zablokované úložiště. Chybová událost LiveView není otevřené načítání stránky: modrá lišta se při chybě nebo odpojení ukončí a běžné operace čekají na odpovídající dokončení. Výběr receptu a dokončená session již nespouštějí periodický přepočet; aktivní vaření jej používá pro aktuální pořadí a časování. Websocket heartbeat je normální udržování spojení a nespouští modrou lištu.

## Ověření a omezení přejímky

Regresní testy jsou v `test/cozy_checkout/cooking/` a `test/cozy_checkout_web/cooking_live_test.exs`. Pokrývají výpočty, opakované řádky, rozsahy a várky, závislosti, kapacity, čekání, snapshot, CAS a převzetí, časovače, import, dotazové počty, AI přes Req.Test a chráněné LiveView cesty. Při původní implementaci byly testy podle AGENTS.md ponechány CI. Při opravě selhání CI 14.12. 2026 bylo lokálně reprodukováno pět původních pádů a ověřena celá sada pro vaření: 28 testů prošlo, včetně nové regrese dokončené session. Celá aplikační sada a navazující browser testy zůstávají k ověření v GitHub CI.

Kompilace, sestavení assetů a kontrola formátu se ověřují samostatně. Skutečné podání, velká várka, telefon/tablet, usínání zařízení a produkční kvalita AI dosud neprošly provozní přejímkou. Neznámé časy a převedené texty proto zůstávají návrhy k ověření.

Rozšíření o web a oprava HTTP připojení byly ověřeny 45 cílenými backendovými testy (včetně Req.Test), pěti klientskými testy a reálným Chromium prohlížečem: připojení bez `randomUUID`, blokované sessionStorage, inline počty stravování zachované po reloadu a ukončení lišty při chybě spojení. Placené volání ani dostupnost všech externích receptových webů tím nejsou označeny za ověřené.

Rozbalovací části knihovny, detailu, editorů a vaření zachovávají otevření i ruční zavření při aktualizacích LiveView. Jejich obsah se dál aktualizuje. Prohlížečová regrese `test/browser/recipe_disclosure_test.py` ověřuje také přepočet porcí, přesun kroků a běžící časovače.
