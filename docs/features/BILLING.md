# Fakturace pobytů

Po zapnutí `ABRA_ACCOMMODATION_ENABLED=true` se vystavené zálohové výzvy a konečné
faktury samy zařadí k přenosu do ABRA. Stav a případné chyby jsou vidět
v seznamu dokladů, u pobytu a ve společném přehledu **Přenosy do ABRA**,
kde lze přenos obnovit. Vystavení dokladu ani potvrzení platby se neautomatizuje.
[Nastavení a provozní postup](../integrations/ABRA_INTEGRATION.md#automatický-export-a-společný-přehled-přenosů).
Ruční export z detailu zůstává dostupný.

## První spuštění

1. Spusťte migrace standardním nasazením. Migrační skript nic nevystavuje,
   nepřenáší staré stavy do plateb a nemění historické ceny ani částky.
2. V **Další agenda → Finance a přehledy → Nastavení fakturace** doplňte skutečné
   sídlo, DIČ, zápis v rejstříku a český bankovní účet dodavatele. Předvyplněný
   název a IČO nejsou kompletní fakturační profil.
3. S účetní nastavte čtyři číselné řady pro aktuální rok: zálohové výzvy, doklady
   k přijaté platbě, konečné faktury a opravné daňové doklady. Číslo je označení +
   čtyřmístný rok + pořadí doplněné nulami. Po prvním použití se řada uzamkne.
   Zálohové výzvy používají označení `COZY-ZF` (např. `COZY-ZF202600009`).
   Migrace zachová již vystavená čísla a nastaví tento prefix pro další výzvy.
   Pro nový rok je potřeba předem založit nové řady. Barové doklady mají vlastní
   původní číslování a jejich nastavení se nemění.
4. V **Ceník ubytování** založte sezony. Kalendář žlutě označuje dny bez ceny.
   Začátek a konec platí včetně; překryvy blokuje i databázové omezení.
5. Ověřte existující `MAILBOX_SMTP_*` a `MAILBOX_SMTP_ENABLED=true`; kopie do Odeslané pošty používají `MAILBOX_IMAP_*`, `MAILBOX_SENT_FOLDER` a `MAILBOX_SENT_COPY_MODE=imap` (viz [konfigurace pošty](../integrations/MAILBOX_SYNC.md)).
   Pro práci s doklady není ABRA ani přístup do účetnictví potřeba.

Volitelná proměnná `CHROME_EXECUTABLE` určuje cestu k prohlížeči (CI ji nastavuje
podle instalace Chrome).

Variabilní symbol nového dokladu tvoří **číslice druhu + čtyřmístný rok +
pětimístné pořadí**. Druhy: `1` zálohová výzva, `2` konečná faktura, `3` doklad
k platbě, `4` oprava. Například `COZY-ZF202600009` má VS `1202600009`.
Pořadí pochází ze stejné místní řady jako číslo dokladu; textový prefix se do
VS nepřenáší. VS má vždy deset číslic, bez zkracování. Řada dovoluje nejvýše
99 999 dokladů ročně pro každý druh; užší nastavená šířka čísla může omezit
kapacitu dříve. PDF, QR platba i ABRA používají stejný uložený VS. Dříve
vystavené doklady a jejich VS se nemění ani při opakování požadavku.

Výchozí splatnost je 14 dnů, měna CZK, jazyk čeština. API přístupy nikdy nepatří
přímo do databáze profilů ani do Git repozitáře.

## Rezervace a skupiny s více plátci

Při založení rezervace vyplňte společné počty dospělých, dětí do 2 let a dětí
do 12 let. Obsazenost funguje již bez kalkulace. Strávníci zůstávají samostatní:
změna fakturovaných osob nepřidá porce ani neobsadí další lůžka.

Termín lze zadat ručně nebo přes **Vybrat rozsah v kalendáři**. První kliknutí
zvolí příjezd, druhé pozdější datum odjezdu. Samostatný posun příjezdu v ručním
vstupu zachová již zvolený počet nocí. Otevřený pobyt může zůstat bez odjezdu;
před vystavením musí mít platný konec. Pokoje jsou ve sbaleném výběru,
přiřazení zůstává zachované i po sbalení. Uložení rezervace a pokojů je atomické;
konflikt dostupnosti neuloží část změn.

Každý běžný pobyt má automaticky jednoho výchozího plátce. Pro skupinu otevřete
fakturaci a před prvním vystavením zvolte **Rozdělit mezi více plátců**:

1. Výchozího plátce upravte na první rodinu a její vlastní počty. Výchozí plátce
   zůstává součástí přehledu a nelze ho odstranit; nemusí představovat vedoucího.
2. Přidejte ostatní plátce jménem a počty osob; e-mail a další údaje jsou volitelné.
   Hosty lze vyhledat podle jména nebo e-mailu od tří znaků; výběr předvyplní
   jméno a e-mail, ostatní údaje doplňte ručně.
   **Uložit a přidat dalšího** vyčistí identifikaci a připraví další formulář.
3. Při prvním rozdělení se uloží společné předvolby cen z dosavadní kalkulace.
   Další plátci je převezmou i po změně katalogu nebo individuální cenové výjimce
   výchozího plátce. Společný termín určí noci. Individuální termín lze doplnit
   ve formuláři plátce, ceny upravit v jeho kalkulaci. Služby a místní poplatky
   se dalším rodinám nekopírují. Každá nová kalkulace má vlastní řádek rekreačního
   poplatku; počet zpoplatněných osob doplňte jednotlivě.
4. Plátce přepínejte záložkami přímo nad kalkulací. Pod nimi se ihned zobrazí
   počty aktivního plátce a editovatelné řádky; souhrn rozdělení a nápověda jsou
   v rozbalovacím přehledu. Záložky obsahují celkový počet osob, rozpad dospělých
   a obou kategorií dětí a ikony dokladů a úhrady s textovými popisky.
   Šedá znamená bez dokladu, oranžová vystavenou zálohu, modrá konečnou fakturu
   a zelená plně uhrazenou konečnou fakturu (přeplatek je navíc označen).
   U záloh se sčítají uložená procenta všech zálohových výzev; u částkových záloh
   se procento odvodí z ceny uložené při vystavení. ZDD se znovu nepřičítají.
   Pozdější změna kalkulace procenta nemění. Pokud u historické výzvy chybí
   podklad, součet procent se označí jako neznámý.
   Přepnutím plátce otevřete jeho odběratele, kalkulaci, náhledy, doklady a platby.
   Vystavení je stále jednotlivé a výslovné. Každý plátce může mít vlastní zálohy,
   ZDD, jednu konečnou fakturu, doplatky a případné opravy/vratky.
5. Zkontrolujte rozdělení osob po kategoriích a použijte **Potvrdit rozdělení**,
   jakmile již nečekáte další plátce. Rozdíl proti společným počtům pouze upozorní.
   Přidání/odebrání plátce nebo změna přiřazených osob potvrzení zruší; samotná
   platba je neruší. Rozdělení lze znovu otevřít ručně.

Přehled uvádí počet čekajících plátců a uhrazených konečných faktur. Skupina je
uhrazená až při dokončeném rozdělení a vypořádání konečných faktur všech aktivních
plátců. Přeplatek jedné rodiny nevyrovná dluh jiné; prodlení kteréhokoli plátce
se promítne do filtru **Po splatnosti**. Výzvy, ZDD a opravy nejsou další konečné
faktury. Nulový doplatek po vlastní záloze nevyžaduje další bankovní příjem.

Již vystavený běžný pobyt nelze dodatečně rozdělit na nové odběratele. U skupiny
připravené před prvním vystavením lze přidávat další plátce postupně. Plátce
s doklady nelze odstranit. Rozdělování společné zálohy nebo bankovního pohybu
mezi více rodin není podporované.

Migrace přiřadí staré kalkulace, odběratele, doklady i platby výchozímu plátci,
aniž změní jejich ID, čísla, částky, PDF nebo účetní identity. Počty převezme
z historických položek osob; neznámé kategorie zachová jako nezařazené osoby
k ručnímu doplnění. Dosavadní pobyty s jedním plátcem mají rozdělení dokončené.
Po vzniku více plátců není bezpečný návrat ke staré aplikaci očekávající jedinou
fakturu na rezervaci; migrace proto nemá destruktivní automatický rollback.
Nové nastavení prostředí ani účetní mapování nejsou potřeba.

## Běžný postup

V části **Doklady** zvolte **Nový doklad → Zálohová výzva / Konečná faktura**.
Přímo nad seznamem se otevře návrh s odběratelem, částkou a konkrétní splatností;
u konečné faktury také s DUZP a odpočtem skutečně přijatých záloh. Výchozí záloha
je 50 %. Pod **Upravit zálohu a splatnost / Upravit data** lze hodnoty změnit;
rozpis položek a DPH je samostatně rozbalovací. Návrh ještě nepřiděluje číslo
ani nevystavuje doklad. Potvrzuje se jediným tlačítkem **Vystavit výzvu / Vystavit
fakturu**, poté se objeví v seznamu s PDF a odesláním.

Odběratele lze upravit přímo v této části. Pokud není uložený, návrh otevře jeho
formulář a nabídne údaje převzaté z rezervace. Před vystavením je nutné je uložit;
povinné je pouze jméno nebo název. Změny odběratele zneplatní dosavadní návrh.
Pokud se podklady mezitím změnily, potvrzení zobrazí nový návrh ke kontrole
místo vystavení podle zastaralých údajů. Zrušení návrhu žádný doklad nevytvoří.

V rezervaci otevřete **Kalkulace, doklady a platby**. Kalkulace eviduje fakturované
kategorie hostů a počty nocí. Obsazenost určují společné počty ubytovaných
v rezervaci, nezávisle na kalkulacích, dokladech a počtech strávníků. Odběratelem může
být host, firma nebo škola. Povinné je pouze jméno nebo název odběratele.
Adresu, zemi, IČO, DIČ a fakturační e-mail lze volitelně doplnit pod **Další údaje**;
prázdné údaje se na dokladu nezobrazují. Pro odeslání e-mailem vyplňte příjemce
v odesílacím formuláři.

Nová kalkulace používá koncové ceny včetně DPH podle dne příjezdu pro celý pobyt,
ve výchozí sazbě 12 %. Polopenze je zahrnuta v jedné ceně; nápoje se účtují na
baru. Další služby mají vlastní sazbu. Každá nová kalkulace obsahuje řádek
**Rekreační poplatek** za **35 Kč za osobu a noc**, v režimu **Mimo předmět DPH**.
Počet nocí se předvyplní podle pobytu. Počet zpoplatněných osob zůstává prázdný
pro ruční doplnění a do té doby se poplatek do ceny nezapočítává. Sazba je zatím
nastavena v kódu; v konkrétní kalkulaci ji lze upravit. Existující kalkulace se
automaticky nedoplňují.
Zdanitelná sazba 0 % a plnění mimo předmět DPH jsou odlišné režimy.

Není-li ceník, cena zůstane nevyplněná. Lze ji doplnit ručně. Změna sezony nebo
dne příjezdu nic sama nepřecení. **Použít aktuální ceník – náhled** zobrazí změny;
potvrzení zkopíruje nové ceny, sazbu i počet nocí do kalkulace. Vystavených dokladů
se úprava nedotkne.

Zálohová výzva není daňovým dokladem a neznamená přijatou platbu. Výchozí návrh
je 50 % ceny pobytu, lze zadat jiné procento nebo částku (částka má přednost).
Nové výzvy v náhledu, detailu i PDF ukazují rozpis dospělých a dětských kategorií,
počet osob, nocí, jednotkovou cenu s DPH a celkovou cenu každé položky. Zahrnou
se i objednané služby. Pod celkovou cenou pobytu je výpočet požadované zálohy:
například **50,00 % z 14 250,00 CZK = 7 125,00 CZK**, nebo údaj o záloze zadané
přímo částkou. Základ a výše DPH se na výzvě nerozepisují. K úhradě i v QR platbě
zůstává pouze požadovaná záloha.

Rozpis a způsob výpočtu se při vystavení ukládají s dokladem; pozdější změna
kalkulace je nepřepočítává. Starší výzvy bez tohoto uloženého rozpisu zachovají
původní souhrnný text. Již uložená PDF se nemění.

Každá skutečně přijatá záloha před dokončením pobytu se zapisuje s datem, částkou,
způsobem a referencí. Vznikne vlastní daňový doklad k přijaté platbě. Platba může
být bez výzvy; několik dílčích plateb vytvoří několik daňových dokladů.
Při potvrzení bankovní platby k dosud neuhrazené zálohové výzvě se zapíše celá
skutečně přijatá částka, i když převyšuje zbývající zálohu (například o 0,50 Kč).
Daňový doklad je na celou přijatou částku. V ABRA se výzvě přiřadí nejvýše
částka, kterou zbývá uhradit; rozdíl zůstává na bankovním pohybu jako přeplatek.
Původní výzva se nemění. Již plně uhrazenou výzvu nelze znovu potvrdit další platbou.

Konečnou fakturu před vystavením zkontrolujte v náhledu, včetně DUZP a splatnosti.
Budoucí DUZP není podporováno. Zálohy se odpočítají v původních základech a DPH,
neuhrazené výzvy nic nesnižují. Finální doklad může mít nulový doplatek nebo
přeplatek. Další skutečné příjmy se přiřazují konečné faktuře. Pozdě objevenou
platbu před DUZP nelze tiše zaevidovat jako doplatek; vyžaduje účetní opravu.

Původní interní kalkulace jsou označené **ceny bez DPH**, včetně starého čísla a
stavu. Neznamenají existenci skutečného dokladu ani peněz. Jejich přecenění je
vědomý krok; další služby při převodu zachovají svou koncovou jednotkovou cenu
zaokrouhlenou na haléře. Historické vystavené doklady se z těchto záznamů nevytvářejí.

Soukromý pobyt dál počítá osoby do kapacity a zachovává stravování, ale je bez
finanční evidence. Označuje se v kalkulaci tlačítkem **Označit soukromý pobyt**;
pokud už existují vydané doklady, tento přepínač není dostupný. Soukromé pobyty
nezobrazují nedoplatek, stav úhrady ani formuláře pro doklady a platby.

V seznamu rezervací se stav dokladů a úhrad odvozuje ze skutečně vydaných dokladů
a ručně zaznamenaných plateb, včetně oprav a vratek. Zálohová výzva neznamená
přijetí peněz a ani plně přijatá záloha neznamená konečnou fakturu. U konečné
faktury se zobrazuje stav úhrady, číslo dokladu, nedoplatek nebo přeplatek a při
kladném nedoplatku po datu splatnosti také **Po splatnosti**. Datum splatnosti
samo se ještě nepovažuje za prodlení. Změna kalkulace nezmění částku vydané
faktury. Filtr **Doklady a úhrady** používá stejná pravidla jako zobrazení.
V řádku je pouze kompaktní štítek stavu úhrady (před vyúčtováním stav zálohy).
Číslo dokladu, částky a podrobnosti jsou v plovoucí kartě po najetí myší,
při zaměření klávesnicí nebo po klepnutí na štítek. Odtud lze otevřít evidenci
pobytu. Kartu zavře Escape nebo kliknutí mimo ni. Finanční stav nelze ručně přepsat.
Nad seznamem je **Zálohovka vydána: X % · A/B rezervací**. Počítá všechny
rezervace odpovídající aktuálním filtrům, včetně dalších stránek; každou rezervaci
s alespoň jednou vydanou zálohovou výzvou započítá jednou. Soukromé i zrušené
rezervace se řídí stejnými filtry jako seznam. Při prázdném výsledku je procento **—**.

V řádku je také **Faktury: odesláno X/Y**, kde Y zahrnuje vydané zálohové výzvy
a konečné faktury všech aktivních plátců. Opakované odeslání stejného dokladu
nezvyšuje počet; daňové doklady k přijatým zálohám ani opravy se nezapočítávají.
**Uvítání** sleduje pouze zprávy z katalogu uvítacích šablon, nikoli vlastní text.
Zobrazuje se i čekání nebo chyba odeslání. Dřívější úspěšné odeslání má přednost
před dalším čekajícím či neúspěšným pokusem. **Odesláno** znamená přijetí
poskytovatelem k odeslání, nikoli doručení nebo přečtení; webhook není potřeba.
Starší e-maily bez uložené historie se jako odeslané nepotvrzují.
Přehled se aktualizuje při otevření seznamu nebo změně filtru.

U rezervace s nalezeným návrhem podle VS se zobrazuje **Platba z banky k ověření**.
Kliknutí otevře dialog přímo nad seznamem rezervací. Vyberte návrh a použijte
**Zkontrolovat přijetí zálohy** nebo **Zkontrolovat přijetí doplatku**. Následuje
stejné ověření v ABRA a výslovné potvrzení jako v přehledu bankovních pohybů.
Samotné otevření dialogu ani náhled platbu nezapisují. Po potvrzení se obnoví
stav úhrady i upozornění v seznamu; dialog ukáže stav zařazeného přenosu a
umožní vybrat další návrh. Zavření zachová filtry a stránku seznamu.
Pravidla párování a účetní synchronizace se nemění; podrobnosti popisuje
[bankovní integrace ABRA](../integrations/ABRA_INTEGRATION.md).

## Aktualizace zálohové výzvy

Pokud na zálohovce chybí například rekreační poplatek, doplňte ho v kalkulaci
jako službu **Mimo předmět DPH**. Otevřete **Detail a historie** zálohové výzvy,
v části **Aktualizovat zálohovku podle kalkulace** zobrazte náhled a potvrďte
**Aktualizovat v Cozy**. Číslo, VS, datum vystavení, splatnost a odběratel zůstávají
stejné. Rozpis a PDF se obnoví. Procentní záloha se přepočítá z nové ceny pobytu;
u částkové zálohy zůstává částka zachovaná, případně ji změňte ve formuláři.

Změnu do ABRA odešlete výslovně tlačítkem **Aktualizovat v ABRA**. Přepisuje se
stejný doklad, včetně nahrazení jeho položek; nevzniká opravný ani další doklad.
Do té doby přehled uvádí **Čeká na aktualizaci zálohovky**. Při chybě lze přenos
opakovat. Pokud jsou zapnuté PDF přílohy, aktualizuje se také dříve ověřené PDF.

Zálohovku lze aktualizovat i po zařazení e-mailu nebo po jeho odeslání.
Aktualizovanou zálohovku můžete znovu odeslat z detailu dokladu; historie
předchozích odeslání zůstává zachovaná. Aktualizace není dostupná po zaznamenání
platby ani po konečném vyúčtování. Rozpracovaný přenos
dokladu nebo PDF nejprve dokončete. Aktualizace v ABRA odmítne uhrazený,
stornovaný nebo jiný doklad. Konečné faktury a ZDD nadále používají opravy níže.

## Opravy a vratky

V detailu faktury nebo daňového dokladu k platbě lze vystavit snížení či zvýšení
ceny s uvedením částky a důvodu. Rozdíl se rozděluje podle původních daňových
skupin. Plná oprava zachová původní zaokrouhlení. Po konečném vyúčtování se
opravuje konečná faktura, nikoli již odpočtený daňový doklad zálohy.

Změna dodavatele v nastavení nemění kopie na dokladech. Odběratele po prvním
vystavení nelze přepsat; změnu identifikace musí řešit účetní opravou. Zálohovou i konečnou fakturu lze smazat z detailu dokladu po potvrzení.
Mazání blokuje jakákoli platba plátce (i částečná nebo později vrácená) a navazující
doklady. Číslo, PDF a historie zůstanou uložené pro audit; běžné přehledy a párování
banky smazaný doklad vynechají. Nová faktura dostane nové číslo.
Přenesená faktura se nejprve stornuje v ABRA po kontrole nulové úhrady.
Při chybě zůstane místní faktura zachovaná a smazání lze opakovat. Nedokončený
export je potřeba nejprve dokončit. Ostatní daňové doklady se nemažou.
Zálohové výzvy lze aktualizovat postupem výše.

Vratku evidujte až po skutečném odeslání peněz a po potřebné opravě dokladu.
Nezdaněný přeplatek konečného vyúčtování lze vrátit přímo. Aplikace neprovádí
bankovní převody; zrušení rezervace také automaticky nevrací peníze.

## PDF, pošta a provoz

Kalkulace pobytu zůstává na samostatné stránce dostupné z rezervace. Přehled
**Doklady** na této stránce nabízí u každého dokladu přímo **Stáhnout PDF**
a **Odeslat e-mailem**. Odeslání otevře dialog s předvyplněným příjemcem,
předmětem a zprávou; údaje lze před potvrzením změnit. Je potřeba potvrdit
souhlas s elektronickou podobou dokladu. Zpráva se zařadí do fronty bez
opuštění kalkulace. **Detail a historie** nadále zpřístupňuje historii pokusů
a opravy dokladu.

PDF vytváří ChromicPDF s lokálním Chromium, bez externích fontů či vzdálených
podkladů. Docker runtime obsahuje Chromium a fonty DejaVu a nastavuje
`CHROME_EXECUTABLE=/usr/bin/chromium`. Dokumenty A4 se ukládají
jako binární data v PostgreSQL spolu s SHA-256. Opakované stažení a e-mail vždy
použijí původní soubor, nikoli aktualizovanou kalkulaci nebo aktuální firemní profil.

### Lokální spuštění PDF a mailboxu

Na lokálním počítači musí být nainstalovaný Google Chrome nebo Chromium. Na macOS
je běžná cesta `/Applications/Google Chrome.app/Contents/MacOS/Google Chrome`.
Pokud se automaticky nenajde, spusťte aplikaci s explicitní cestou:

```sh
CHROME_EXECUTABLE="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" iex -S mix phx.server
```

Po změně cesty nebo aktualizaci nastavení rendereru aplikaci restartujte.
Renderer se spustí až při prvním PDF. Používá vlastní dočasný profil a jednu
browserovou instanci, takže funguje také s běžným Google Chrome 136+ a již
otevřeným osobním prohlížečem. Chrome 136+ vyžaduje samostatný profil pro
`remote-debugging-pipe`: https://developer.chrome.com/blog/remote-debugging-port.
Profil se při řádném zastavení aplikace odstraní.

Vytváření PDF běží mimo databázovou transakci. Pád nebo timeout Chromia vrátí
zachycenou chybu, kterou zobrazí stažení i podrobnosti e-mailového pokusu.
Chromium používá `--disable-dev-shm-usage`, aby v Dockeru nebylo omezené malým
`/dev/shm`; pro pracovní paměť potřebuje dostatek místa v `/tmp`. Stderr Chromia
zůstává viditelný i v produkčních kontejnerových logách, takže lze rozlišit
problém se spuštěním od nedostatku paměti nebo jiného pádu. Hotové PDF se uloží
pod krátkým zámkem; souběžné požadavky vždy dostanou původní uložené bajty.

Chromium při startu potřebuje také zapisovatelné XDG adresáře pro konfiguraci,
cache a Crashpad; samotný `--user-data-dir` je nenahrazuje. Docker image vytváří
`/app/.chromium/config` a `/app/.chromium/cache`, vlastníkem je uživatel `nobody`,
a nastavuje `XDG_CONFIG_HOME` a `XDG_CACHE_HOME`. Pokud Coolify tyto proměnné
přepisuje, musí rovněž odkazovat na adresáře zapisovatelné uživatelem aplikace.
Viz [dokumentace Chromia v kontejnerech](https://pptr.dev/troubleshooting#running-in-read-only-containers).

`ChromicPDF.Connection.ConnectionLostError` pouze oznamuje ukončení prohlížeče;
nepotvrzuje příčinu. V logu hledejte výstup Chromia před touto výjimkou. Například
`chrome_crashpad_handler: --database is required` může ukazovat na nezapisovatelné
XDG adresáře. Samotný text výjimky doporučuje `discard_stderr: false` i tehdy,
když už je tato volba zapnutá. Při pokračujícím pádu ověřte verzi Chromia a
případné OOM ukončení na hostiteli.

Chyba generování PDF neruší vystavený doklad ani jeho číslo. U existujícího
dokladu po odstranění příčiny znovu klikněte na **Stáhnout PDF**; není potřeba
vystavovat nový doklad. Platí to i po vyčerpání automatických pokusů PDF úkolu.

Development používá `Swoosh.Adapters.Local`: zpráva se zobrazí v `/dev/mailbox`
až po úspěšné přípravě přílohy. Nepotřebuje Resend API klíč. Pokud původní úkol
vyčerpal pět pokusů (`discarded`), po opravě odešlete zprávu z detailu dokladu
znovu; samotný restart vyčerpaný úkol neobnoví.

Bankovní údaje musí být platný český účet (nejvýše deset číslic základního čísla,
až šest číslic předčíslí a čtyři číslice kódu banky). Nesprávný účet se nově
neuloží jako IBAN. U starších dokladů s nesprávným uloženým údajem se nevytváří
neplatný QR kód. Oprava profilu nemění již vystavený doklad; u nesprávné zálohové
výzvy vystavte novou výzvu s opravenými údaji.

Předmět e-mailu se v editoru předvyplňuje názvem druhu dokladu a termínem pobytu
z uloženého snapshotu dokladu, bez čísla dokladu. Tělo obsahuje podpis penzionu;
obsah lze před odesláním upravit. Zpráva obsahuje textovou i HTML verzi,
ve které jsou první dva řádky podpisu tučné a web je klikací. Uživatelský text
se při převodu do HTML bezpečně escapuje.

Fronta Oban `billing` má souběžnost 2. Generování PDF i e-mail se opakují až
pětkrát. Při chybě prvotního generování lze PDF znovu připravit stažením. E-mail
vyžaduje zaznamenaný souhlas s elektronickou podobou. Produkční odesílání používá
společný SMTP outbox se stabilní identitou každého požadavku. SMTP pokus se trvale
označí před připojením; opakovaná úloha jej znovu neodešle. Při nejasném výsledku
se automatické odesílání zastaví. Stav ověřte v komunikaci rezervace, kde lze
potvrdit přijetí nebo neodeslání a následně výslovně opakovat pokus. Vědomé nové
odeslání z fakturace vytváří nový požadavek; před ním ověřte nejasné předchozí pokusy.

Přijatá zpráva včetně nezměněného PDF dostane samostatnou úlohu pro uložení
kopie do Odeslané pošty přes IMAP. Chyba ukládání kopie nikdy znovu nevolá SMTP.
PDF MIME zdroj používá existující privátní úložiště příloh; v Coolify zachovejte
trvalý svazek pro `MAILBOX_ATTACHMENTS_SPOOL_DIR`. Historie faktury se aktualizuje
i po ručním vyřešení nejasného výsledku nebo nalezení shodné serverové kopie.
Resend zůstává dostupnou závislostí pro případný budoucí návrat; produkce ho
nepoužívá ani při výpadku SMTP. Již přijaté požadavky se nepřevádějí a neodesílají znovu.

Při nasazení nejprve nechte doběhnout nebo pozastavte staré emailové workery,
pak spusťte migraci a novou verzi. Migrace označí staré stavy `sending`/`retrying`
jako nejasné, aby se dřívější pokus přes Resend automaticky neopakoval přes SMTP.
Tyto staré požadavky ověřte v historii poskytovatele/schránce a případně odešlete
novou zprávu. Nové SMTP požadavky se řeší přímo ve společné komunikaci.

Pokud doklad odešlete mimo aplikaci (například samostatným e-mailem škole),
zvolte u konkrétního dokladu **Zaznamenat ruční odeslání**. Vyplňte datum
(předvyplněný dnešek, lze zadat minulost) a případně poznámku. E-mail příjemce
se nezadává. Záznam neodesílá zprávu, nevytváří PDF, nemění úhradu ani neruší
čekající odeslání z aplikace. Doklad lze nadále odeslat tlačítkem **Odeslat e-mailem**.

U dokladu ve fakturaci pobytu se zobrazí **Odesláno ručně** s posledním datem
platného ručního odeslání. Platné ruční záznamy se započítávají také do souhrnu
odeslaných faktur v přehledu rezervací; každý doklad se počítá nejvýše jednou.
Společná historie v detailu dokladu zobrazuje ruční záznamy i odeslání z aplikace.
Tlačítko **Opravit** uloží novou verzi data a poznámky a zachová původní záznam.
**Zrušit záznam** jej vyřadí ze souhrnu, ale ponechá v historii. Oprava ani zrušení
nemění historii odesílání z aplikace. Správa záznamů vyžaduje správní PIN stejně
jako ostatní fakturační obrazovky.

Stav **Odesláno** znamená přijetí poskytovatelem, nikoli potvrzené doručení.
Přehled historie obnovte tlačítkem; technické chyby a vyčerpané úkoly najdete
v Oban dashboardu. Nefunkční odesílání nebrání stažení dokladu.

Databázové zálohy musí obsahovat tabulky `billing_*` včetně PDF. Nastavte jejich
uchování nejméně podle zákonné desetileté lhůty a pravidelně ověřujte obnovu
souborů i kontrolních součtů. Neprovádějte automatické mazání těchto dat spolu
s rezervací. Stažení PDF i všechny stránky fakturace vyžadují správní relaci.

## Ověření a účetní integrace

```sh
PGUSER=elixir PGPASSWORD='' mix test test/cozy_checkout/financial test/cozy_checkout_web/live/financial test/cozy_checkout_web/billing_live_test.exs
PGUSER=elixir PGPASSWORD='' mix precommit
```

Nové testy ověřují sezony, chybějící ceny, zálohy, haléřové odpočty, opravy,
vratky, izolaci obsazenosti, skutečné vícestránkové PDF, přílohy e-mailů,
autorizaci i souběh oddělených databázových spojení. E-mailový test používá
Swoosh test adapter; neodesílá zprávy hostům. Pro produkční kontrolu použijte
vlastní testovací rezervaci a vlastní testovací e-mailovou adresu.

Integrace do ABRA Flexi podporuje export zálohových výzev a konečných faktur
s odpočty a výslovné potvrzování bankovních záloh i doplatků. Zapnutí, podmínky
zapojení nových pobytů a obnovu chyb popisuje
[provozní návod ABRA](../integrations/ABRA_INTEGRATION.md).
Hotovostní ZDD, opravné doklady a vratky nemají automatickou účetní cestu;
omezení a nutné účetní ověření shrnuje [podklad pro účetní](../integrations/ABRA_ACCOUNTANT_REVIEW.md).
Volitelné [PDF přílohy v ABRA](../integrations/ABRA_PDF_ATTACHMENTS.md) mají
vlastní přepínač a stav nezávislý na účetním exportu. Barový export je oddělený.
