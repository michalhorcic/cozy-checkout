# Recepty a režim vaření

## Čtení a příprava

Knihovna vyhledává recepty a pod dostupným filtrem rozlišuje stav postupů.
Počet metod a počet vyzkoušených metod jsou oddělené: vyzkoušená metoda
nepotvrzuje ostatní metody téhož receptu. Název otevře čtecí detail;
**Upravit recept** a **Upravit postup** vedou do editorů.
Dávka je kompaktní rozbalovací panel. Suroviny, postup a poznámky
zůstávají dostupné; **Nákladovost** otevírá samostatnou stránku s cenami porcí
a rozpadem surovin. Varianty jsou samostatné recepty, metody jsou alternativy
nad stejnými stabilními řádky surovin.

Editor postupu zadává použité množství v jednotce řádku pro základní dávku,
nikoli podíl 0–1. Rozlišuje i stejně pojmenované řádky; nabízí **Vše zbývající**
a hledání dalších řádků. Prázdné množství odstraní vazbu z kroku.
Používá Decimal a zachovává nezměněné původní podíly. Pokud množství nelze
přesně vyjádřit stávajícím podílem, uložení odmítne; potichu jej nezaokrouhlí.
Součet podílů nesmí překročit 1. Nerozdělené množství potřebuje vysvětlení.
Neúplné rozdělení bez vysvětlení zablokuje nový start vaření.

Práce, proces a kontrolní minutka mají minuty a sekundy; prázdná doba zůstává
neznámá. Parametry kroku jsou volitelné: teplota zařízení, cílová teplota jádra,
režim, vlhkost a rada pro příště. Neodvozují se z počtu porcí ani z volného textu.
Dřívější pole `maximum` se nově nenabízí; uložený historický limit lze výslovně
zrušit. Nejde o realizovaný alarm maximální doby.

Nový krok následuje po předchozím. Přesun běžného lineárního postupu přepojí
návaznosti; pokročilé souběžné vazby se zachovávají a jsou dostupné v detailu.
**Použít běžné pořadí** je výslovně nahradí po potvrzení. Editor chrání neuložené
změny při přepnutí metody i odchodu a má dostupné sticky uložení.
**Použít tuto metodu jako výchozí** uloží pořadí metod s kontrolou revize.
Změna vyzkoušeného postupu ruší jeho původní ověření, není automaticky novým
praktickým vyzkoušením.

## Start a pracovní pohled

Z menu použijte **Uvařit toto podání**. Počty a dětský koeficient se převezmou
podle jídla. Vybavení odpovídá zvoleným metodám, jediná metoda nepotřebuje
výběrový seznam. Nevyzkoušený postup a otázky zůstávají viditelné.
Příloha bez postupu má odkaz na doplnění. Čas výdeje je nepovinný a místní čas
prohlížeče se převádí na UTC s offsetem platným pro zadané datum.

Nové menu session mají ve snapshotu explicitní `menu_item_id`. Opakované
odeslání startu pro stejné rozvařené podání vrátí existující session pod zámkem
rezervace. Starší session bez této vazby zůstávají dostupné vlastní URL
a v rozvařených plánech. Změněné menu nebo počty vyžadují nové načtení.

Hlavní pohled koordinuje celé podání pro jednoho kuchaře napříč fázemi.
Ukazuje jednu kartu s pokynem, přesnými množstvími aktuální várky, parametry
a hlavní akcí. **Celý postup** otevře všechny kroky jedním dotykem. Prohlížení
karty nemění její stav; tik hodin ani vypršení kontroly nepřesune čtenou kartu.
Při čekání lze otevřít jeden dostupný návrh práce se známou dobou,
který se vejde před nejbližší kontrolu. Po vypršení kontroly se další práce
během čekání nenabízí, dokud kuchař kontrolu nevyřeší. Neznámé doby nevytvářejí přesný slib výdeje.
Pracovní obrazovka skrývá běžnou administrativní navigaci; vlastní odkaz Zpět ji
opět zpřístupní. Tisk, zvuk a Wake Lock jsou v nastavení.

Jeden výpočet dostupnosti používá doporučení, karty i serverové příkazy.
Blokovaná karta uvádí konkrétní návaznost, časový odstup, probíhající práci
nebo vybavení. Nenabízí vykonatelnou počáteční akci. Manuální úkon vyžaduje
pouze **Hotovo**. **Spustit proces** atomicky zahájí časovaný krok,
obsadí vybavení a založí jeho kontrolní minutku. Kliká se až po skutečném
zahájení procesu; od té chvíle jsou ruce volné pro další práci. Opakování nepřepíše deadline.
Starší složené kroky mohou mít v nabídce Další uvolnění rukou po přípravě;
ani uplynutí odhadované aktivní doby samo nepotvrzuje dokončení ruční práce.

**Hotovo** a **Přeskočit** jsou vědomé ukončení procesu: uvolní vybavení a odstraní
jeho minutku. Přeskočení upozorní na uvolněné návaznosti. Vrácení stavu je možné,
jen pokud nebyla zahájena závislá práce. Samotné vypršení minutky nikdy krok
nedokončí ani neuvolní vybavení.

## Minutky, návrat a přístup

Minutky jsou pojmenované jídlem, krokem a případně várkou, řazené podle kontroly.
Čas se počítá ze skutečného deadline. **Zkontrolovat** otevře příslušný krok,
**Ještě minutu** nastaví další kontrolu bez dokončení procesu; u již prošlého
termínu se přidaná minuta počítá od nynějška. Detail minutky zpřístupní úpravy,
výslovné pozastavení jedné minutky a zrušení. Pozastavená minutka je označená.

Globální zmrazení času není dostupné. Odchod, odpojení, uspání ani návrat
neposouvají deadline. Staré příkazy `pause`/`resume` pouze odstraní historický
příznak globální pauzy; staré uložené časy neposouvají.
Připojení je viditelné; rozepsané formuláře poznámek používají obnovu LiveView.
PIN, časový limit admin relace a výslovné převzetí jiným zařízením zůstávají.
Po zámku je třeba znovu zadat PIN; minutky mezitím pokračují. Zvláštní výjimka
pro dlouhé vaření zatím není zavedená a patří do provozního rozhodnutí.

Zvuk je nutné aktivovat dotykem; stav zapnutí zůstává viditelný po aktualizacích.
Wake Lock je volitelný a dostupný jen v podporovaném prohlížeči.
Stránka na pozadí nebo zamčený telefon neposkytuje spolehlivý alarm.
Nejde o plný offline provoz ani spolupráci více kuchařů.

## Přesnost, snímky a zkušenosti

Dětské koeficienty, stabilní ID řádků, menší poslední várka a rozsahy množství
zůstávají založené na Decimal. Rozsah typu „600–750 ml“ se přepočte jen při přesné
shodě dolní hodnoty a jednotky s normou. Nákup a náklady používají původní normu.
Časy ani teploty se nenásobí počtem porcí. Neprovádějí se smyšlené převody kg/ks.
Vaření neodepisuje sklad ani mrazák.

Přepočet porcí je možný **před zahájením práce**. Jakmile existuje stav kroku
nebo minutka, server změnu odmítne: již použitá množství nelze přepsat.
Výpočet dorovnání rozvařené dávky zůstává otevřený pro skutečné provozní ověření.
Katalog ani změna receptu nezasáhnou rozvařené nebo hotové snímky.

**Poznámka ke kroku** ukládá zkušenost spolu s metodou, dávkou a várkou. Volitelný
návrh může změnit konkrétní pokyn, radu, dobu, parametry nebo přesně vybraný řádek
normy pro základní dávku. Minutka ani naměřený interval návrh nevytvářejí automaticky.
Panel **Zkušenosti a změny pro příště** porovná původní a navrhovanou hodnotu.
Pouze zaškrtnuté návrhy a výslovné **Uložit vybrané změny do receptu** mění katalog.
Samotná poznámka zůstává v historii vaření; text automaticky neovlivní normu.

Zápis zkontroluje ovládající zařízení, revizi session i receptu a uloží historii
před/po v jedné transakci. Opakované převzetí stejného návrhu nemění recept znovu.
Při konfliktu nic nepřepíše. **Porovnat s aktuálním receptem** načte nové hodnoty,
ukáže také původní hodnotu z vaření a umožní nový vědomý výběr. Odebraný krok či
řádek nebo změna jednotky či základní dávky normy vyžadují nový návrh; nelze je
bezpečně automaticky přepočítat. Příští vaření použije uložené hodnoty a radu
přímo u kroku. Změněné normy ruší ověření metod; změněný postup ruší své ověření.

Norma ovlivní budoucí nákup a kalkulace i opětovný přepočet starších menu.
Uživatelské rozhraní na tento dopad upozorňuje před návrhem změny.
Vydané doklady a finanční snapshoty zůstávají beze změny.
Historické celkové textové zkušenosti zůstávají zachované bez smyšlené vazby na krok.

## Nasazení a kompatibilita

Tato úprava nepřidává databázovou migraci ani konfiguraci. Používá existující
JSON snapshot, stav session a `cooking_notes`. Volitelné `parameters` rozšiřují
stávající kontrakt dokumentu; staré dokumenty zůstávají validní. ID kroků a řádků
se nemění. Nové snapshoty navíc uchovávají zdrojové ID kroku a základní normu
s její jednotkou pro návrhy. U starých snapshotů není návrh normy bez těchto
údajů povolený; textové poznámky a změny postupu fungují i nad nimi.

U nového prostředí spusťte existující Ecto migrace včetně
`20261214120000_add_recipe_cooking.exs` a standardní sestavení assetů.
Volitelný import `mix recipes.import_procedures` zachovává normy a existující
metody; importované postupy zůstávají návrhy k ruční kontrole. Nevytváří
ověřené provozní časy nebo gramáže. Před nasazením použijte standardní zálohu.
Před návratem ke starší aplikaci dokončete nové vaření a zazálohujte poznámky;
stará verze nové strukturované zkušenosti neumí obsluhovat a odmítne editaci
postupu s novým polem `parameters`.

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

Podklad implementace je `origin/main` na `f9272f8`; navazuje na návrhové PR #217,
které se tím automaticky neslučuje. Stav a otevřené otázky obsahuje
[implementační plán](../plans/2026-12-14-recepty-a-vareni-ux.md).

Lokálně ověřeno na připnutém Elixir 1.20.4 / OTP 29.1: kompilace s kontrolou
varování, sestavení assetů, projektový formatter, přísné sestavení dokumentace
a kontrola diffu. Při prvním předání byly backendové testy ponechány CI.
Následné CI našlo jediné selhání z 1 697 testů: volba výchozí metody nezvýšila
revizi receptu, takže zastaralý editor nebyl odmítnut. Prázdný changeset s pouhým
optimistickým zámkem totiž sám nevynutí UPDATE. Uložení, archivace i volba výchozí
metody nyní výslovně provedou revizní zápis pomocí `force: true` ve stejné transakci.
Selhání bylo místně reprodukováno a po opravě prošlo **75 souvisejících testů**
(vaření, AI, recepty a jejich LiveViews), včetně nových kontrol revizí všech tří
cest. Zbytek sady a WebKit ověří uživatel v CI; na jeho dokončení se zde nečeká.

Prohlížečové scénáře `test/browser/cooking_workspace_test.py` a
`test/browser/recipe_disclosure_test.py` prošly v Chromium s izolovanými testovacími
daty. První pokrývá mobil 360/390 px a tablet 768/1024 px, text 200 %, dvě souběžné
kontroly, blokovaný krok, rozepsanou poznámku i obnovení spojení, návrat, výslovné přijetí rady i normy
a jejich použití příště při zachování původního snímku. Druhý pokrývá rozbalovací
panely při změně dávky, přesunu kroků a aktualizacích minutek. Oba jsou zapojené
i do WebKit úlohy v CI; místní Chromium není důkazem výsledku WebKit CI.

Skutečné podání, velká dávka v zařízení, uspání telefonu, slyšitelnost alarmů,
mokré ruce, volba pilotních norem a delší čekání vyžadují fyzické provozní ověření.
Klikací koncept ani testovací množství nejsou skutečné kuchyňské normy.
