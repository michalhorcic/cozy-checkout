# Čtení e-mailové schránky

Lokální korespondence používá jednu schránku a dvě explicitně povolené složky. Import
neodesílá zprávy, neoznačuje je jako přečtené, nepřesouvá je a nemaže je. Odpovědi lze
připravit jako koncept v Cozy a po samostatném zapnutí SMTP výslovně odeslat;
odesílací část je popsána níže. Automatické přiřazování k rezervacím není zapnuté;
nové zprávy najdete v administraci na `/admin/correspondence` a přiřadíte ručně.

Jde o průběžný import, nikoli obousměrné zrcadlení schránky. Smazání nebo přesunutí
již importované zprávy v jiném klientu neodstraní místní kopii v Cozy Checkout.
Další synchronizace načítá nové zprávy podle UID; zpětně neporovnává existenci
všech uložených zpráv na serveru. Místní obsah a přiřazení k rezervaci zůstávají
zachované i po odstranění zprávy z původní schránky.

## Konfigurace v Coolify

Funkce je ve výchozím stavu vypnutá. Přidejte tyto proměnné prostředí a restartujte aplikaci:

| Proměnná | Význam |
| --- | --- |
| `MAILBOX_SYNC_ENABLED` | `true` pro zapnutí, jinak vypnuto |
| `MAILBOX_IMAP_HOST` | Hostitel IMAP serveru |
| `MAILBOX_IMAP_PORT` | Implicitní TLS, výchozí `993`; STARTTLS není podporovaný |
| `MAILBOX_IMAP_USERNAME` | Přihlašovací jméno |
| `MAILBOX_IMAP_PASSWORD` | Heslo / heslo aplikace, uložit jako secret |
| `MAILBOX_ACCOUNT_ID` | Stabilní místní označení účtu, výchozí `primary`; při přechodu na jinou schránku změnit |
| `MAILBOX_INBOX_FOLDER` | Přesný název složky příchozí pošty na serveru |
| `MAILBOX_SENT_FOLDER` | Přesný název složky odeslané pošty; musí být jiný než příchozí |
| `MAILBOX_IMPORT_SINCE` | Povinné pevné datum `YYYY-MM-DD`, nikoli datum v budoucnosti |

Bez úplné a platné konfigurace se schránka nečte. TLS ověřuje certifikát a název
serveru proti systémovým CA; není dostupná volba pro vypnutí ověření. Názvy složek
se posílají jako IMAP quoted strings. Pro ne-ASCII názvy použijte serverový název
v IMAP modified UTF-7; automatické vyhledávání a převod názvů není v této etapě.
Připojení používá LOGIN přes TLS; OAuth není součástí tohoto adaptéru.

`MAILBOX_IMPORT_SINCE` je včetně zadaného dne podle IMAP `SINCE`, tedy podle
serverového INTERNALDATE, nikoli hlavičky Date. Rozsah se s časem neposouvá. Pro
pilot vyberte výslovně krátkou historii. Změna data spustí nový průchod nastaveným
rozsahem s deduplikací; dříve uložené zprávy tím nejsou smazané. Pokud nastavíte
starší datum, získáte také starší zprávy. Časové okno pro automatické párování bude
samostatné nastavení v další etapě a bude se vyhodnocovat vůči datu zprávy.

## Spuštění a průběh

1. Spusťte migrace včetně `20261202170000_add_mailbox_sync.exs`.
2. Ověřte názvy složek a ukládání odeslaných zpráv z eM Clientu na server.
3. Na testovacím účtu nastavte krátký rozsah, zapněte import a v administraci
   klikněte na **Synchronizovat nyní**. Cron stejnou práci zařazuje každých 5 minut.
4. Přehled se automaticky obnovuje každé 3 sekundy. Každá složka ukazuje, zda
   čeká na první import, je ve frontě, právě stahuje, čeká na opakování, selhala
   nebo import dokončila. **Obnovit stav** umožňuje okamžité ruční obnovení.
   Nové zprávy se v seznamu objeví po úspěšné dávce bez obnovování stránky;
   hledání a otevřený text zůstávají zachované.
5. Otevřete příchozí zprávu i odpověď, přiřaďte je k testovací rezervaci a zkuste
   zprávu přesunout i odpojit. Další import nesmí ruční rozhodnutí přepsat.

Každá dávka načte nejvýše jednu zprávu do 23 MB raw MIME a prohledá nejvýše 20 oken po 500 UID.
Nejde o počet po sobě jdoucích zpráv: UID mohou mít mezery. Po úspěšném uložení
se pokračuje další dávkou; celá úloha má limit 2 minuty a nejvýše 5 pokusů, další
pravidelný běh může navázat i po vyčerpání pokusů. Počáteční import se tedy může
skládat z více dávek. Počet dotazů pro stavový přehled je konstantní: tři hromadné dotazy na složky
s počty, úlohy Obanu a poslední chyby. Nevzniká dotaz na každou složku či zprávu;
časová osa nadále používá jeden dotaz bez těl zpráv. Seznam se znovu načte pouze
při změně poslední úspěšné dávky nebo počtů po opakování chyby, nikoli při každém
tiknutí časovače.

Počty představují jedinečné místní zprávy v dané složce přes všechny dosud
načtené generace UIDVALIDITY; kopie z nového průchodu počet nezvýší. Chyby se
počítají jako zdrojové výskyty, včetně starších generací. Počty se mění až při
commitu dávky. Nejde o počet zpráv dosud zbývajících na serveru a nezobrazujeme
nepodložený procentní odhad. Stav „Stahuje se“ vychází z běžící úlohy Obanu,
nikoli z neaktualizovaného příznaku v databázi.

Obsah, výskyt ve složce a kurzor se zapisují v jedné transakci. Databázový advisory
lock chrání složku i mezi uzly aplikace. Při výpadku před commitem se dávka vrátí;
opakování je idempotentní. Změna UIDVALIDITY obnoví průchod povoleným rozsahem.
Výskyty staré generace zůstávají dohledatelné. Stejná zpráva v obou složkách se
sloučí pouze při shodě otisku dekódovaných stabilních hlaviček, struktury a obsahu
včetně příloh. Message-ID s odlišným obsahem zůstává samostatnou zprávou. Zprávy bez
Message-ID používají stejný obsahový otisk. Směr lokální zprávy určí první uložený
výskyt; u kopie ve druhé složce se existující směr nepřepisuje.

## MIME a chyby

Preferuje se text/plain, HTML se převádí na escapovaný prostý text bez stahování
obrázků nebo odkazů. Podporované znakové sady: UTF-8/ASCII, ISO-8859-1/2 a
Windows-1250/1252 (také aliasy CP1250/1252, x-cp1250/1252 a latin1/latin2). Přílohy se zpracují pro identitu zprávy, ale jejich obsah ani
originál RFC822 se do databáze neukládá. V otevřené zprávě lze přílohy stáhnout; limity a provozní podmínky jsou níže.
Nepodporovaná znaková sada se eviduje jako `unsupported_charset`, neplatný text
s chybnými UTF-8 bajty se po striktním pokusu načte náhradním postupem,
chybějící/poškozené základní údaje se evidují jako `invalid_headers`
a ostatní chyby parseru jako `invalid_mime`. Chybějící nebo nečitelné Date používá
validní INTERNALDATE; datum se neodhaduje podle dneška. Zprávy bez viditelných To/Cc
(například skryté kopie) se přijímají s prázdným seznamem příjemců; UI uvádí, že
příjemce není v hlavičce uveden, místo doplnění neověřené adresy.

Příliš velká nebo nečitelná zpráva se eviduje podle složky, UIDVALIDITY a UID bez
obsahu; neblokuje další UID. Přehled nabízí nejvýše 30 posledních chyb a tlačítko
**Zkusit znovu**. Po změně UIDVALIDITY se staré UID nesmí použít pro načtení z nové
generace; takový pokus bezpečně selže a nový průchod případně vytvoří nový výskyt.
Zpráva smazaná mezitím ze serveru zůstává jako `message_unavailable`.

Při chybě připojení zkontrolujte konfiguraci, TLS a dostupnost serveru; poté úlohu
opakujte z administrace nebo vyčkejte na cron. Job arguments neobsahují přihlašovací
údaje. Provozní log obsahuje kategorii, ID složky, počet a kurzor, nikoli obsah
zpráv, serverové odpovědi nebo hesla. Stav poslední úspěšné dávky v administraci
je pro jednoznačnost označen UTC; datum zprávy se v časové ose zobrazuje v Praze.

### Diagnostika synchronizace

Log `Mailbox synchronization failed` obsahuje přímo v textu `category=…` a
`mailbox_id=…`, takže diagnostika funguje i bez zapnutého zobrazování Logger
metadat. Stejná kategorie je v administraci u poslední chyby složky:

| Kategorie | Co ověřit |
| --- | --- |
| `imap_dns_failed` | IMAP hostitele a DNS |
| `imap_connection_refused` / `imap_connect_timeout` | Port 993, firewall a dostupnost serveru |
| `imap_tls_failed` | Implicitní TLS, správného hostitele a certifikát |
| `imap_greeting_failed` | Zda cílová služba odpovídá jako IMAP |
| `imap_login_failed` | Přihlašovací jméno (obvykle celá adresa), heslo schránky / aplikace a povolení IMAP; může jít i o chybu komunikace v této fázi |
| `imap_examine_failed` | Přesný serverový název složky a oprávnění k jejímu čtení |
| `imap_invalid_mailbox` | Odpověď serveru neobsahuje očekávané UIDVALIDITY nebo UIDNEXT |
| `imap_io_failed` / `imap_command_failed` | Komunikaci s IMAP během importu |
| `sync_exception` | V logu je také třída výjimky a místo v kódu; ověřit migrace a ukládání |
| `uid_validity_changed` | Starý chybný výskyt už nelze načíst pomocí jeho UID; spustit běžnou synchronizaci |

Text výjimky, argumenty stacktrace, serverové odpovědi a neznámé detaily chyb se
nevypisují: mohou obsahovat zprávy nebo přihlašovací údaje. Neznámá chyba zůstává
`sync_failed`. Samotný řádek `Sync.run/4` za SQL dotazem není určením příčiny.

## Vypnutí a omezení

Nastavte `MAILBOX_SYNC_ENABLED=false` a restartujte aplikaci. Další běhy nic nečtou;
rozběhnutou úlohu lze zrušit v existujícím Oban dashboardu. Uložená korespondence
zůstane dostupná jen za admin PINem. Mazání a retenční politiku lokálních kopií
stanovte před produkčním pilotem, včetně přístupu k zálohám.

OAuth ani podpora více účtů v jednom běhu nejsou implementované. Produkční schránka nebyla při vývoji
použita. Testy používají izolovaný adaptér a skriptovaný TLS transport; ověřují
čtecí příkazy a nastavení ověření TLS, nikoli skutečné spojení s poskytovatelem.
Před produkčním zapnutím je nutný pilot na izolované skutečné IMAP schránce.


Při nulovém počtu bez chyb může import zatím procházet staré či prázdné rozsahy
UID před první zprávou vyhovující datu. Prázdné rozsahy přeskakuje až po 20 oknech
za běh; po nalezení shod načítá jednu zprávu v dávce. Podrobnosti průchodu
ukazují poslední prohledané UID a log úspěšné dávky obsahuje `found`, `cursor` a
`more` přímo v textu. Pokud se kurzor a čas dávky mění, import postupuje, i když
zatím nebyla uložena žádná zpráva. Pokud rostou chyby, je nutné řešit jejich
kategorii; pokud se nehýbe ani čas dávky, nejde o potvrzený postup importu.


Po aktualizaci dekodéru klikněte u dosavadní chyby na **Zkusit znovu**. Opravená
zpráva se načte, jinak se uloží přesnější kategorie. Staré obecné chyby zůstávají
obecné až do tohoto pokusu; obsah ani přihlašovací údaje se do diagnostiky nelogují.
U starších chyb bez uložených hlaviček vidíte jen složku a UID, dokud nepoužijete
**Zkusit znovu**. Nové chyby doplňují dostupný náhled odesílatele a předmětu. Původní příčinu
konkrétní zprávy nelze z historického `invalid_mime` zpětně určit.


### Náhradní dekódování neplatného UTF-8

Pokud zpráva selže výhradně na neplatném kódování textu, dekodér ji zkusí znovu
s náhradou neplatných bajtů a neúplných UTF-8 sekvencí symbolem `�`. Zachová přitom
platné UTF-8 části. Znakovou sadu automaticky neodhaduje: diakritika v poškozené
části může zůstat nečitelná. Pro přesné údaje ověřte originál v e-mailovém klientu.
Nepodporovaná znaková sada a skutečné chyby MIME se tímto postupem neobcházejí.

Migrace `20261202180000_add_correspondence_encoding_repaired.exs` přidává příznak
`encoding_repaired` (u dosavadních zpráv false). U opravené zprávy se v časové ose
zobrazuje upozornění. Bez další konfigurace. Staré výskyty s `invalid_encoding`
zkuste po nasazení znovu načíst tlačítkem **Zkusit znovu**; po úspěchu zmizí z chyb.

Původní neplatné bajty se používají také v otisku obsahu, aby dvě odlišné poškozené
zprávy se stejným výsledným textem a Message-ID nesplynuly. Otisk přitom ignoruje
transportní hlavičky jako Received, takže kopie v jiné složce zůstává deduplikovatelná.
Platně dekódované zprávy zachovávají původní otisky. Původní RFC822 obsah se stále
neukládá a originál ve schránce se nemění.

## Návrhy přiřazení a irelevantní zprávy

U nepřiřazených zpráv se počítají návrhy podle přesné adresy kontaktního hosta
na rezervaci a data zprávy. U příchozí zprávy se porovnává odesílatel, u odchozí
příjemci (To i Cc uložené v importu). Ignoruje se pouze velikost písmen a okolní
mezery; nepoužívají se podobné předměty ani odhady z textu. Nově se nabízí také
samotná shoda neveřejné domény podle pravidel níže. Známé vlastní
adresy aplikace (`email_from_address` a e-mailové IMAP username) se vyloučí.
U odchozí zprávy se vyloučí i její skutečná adresa odesílatele, například další
alias schránky; její doména se nepoužije jako podklad doménové shody.

Výchozí okno je 180 dní před příjezdem až 30 dní po odjezdu, včetně hranic.
Počítá se podle pražského dne zprávy, nikoli dnešního dne ani počátku importu.
Pokud chybí odjezd, použije se pro konec okna příjezd. Volitelné env proměnné:

```env
MAILBOX_MATCH_DAYS_BEFORE=180
MAILBOX_MATCH_DAYS_AFTER=30
```

Platný rozsah každé hodnoty je 0 až 3650 dní. Neplatná hodnota návrhy vypne s
upozorněním v UI, aniž by zastavila import nebo běžné ruční přiřazování.

Návrhy zahrnují nesmazané upcoming/active/completed rezervace s nesmazaným hostem;
zrušené a smazané rezervace nikoli. Dokončený pobyt je viditelně označený. Běžné
ruční vyhledávání nadále nabízí jen upcoming/active rezervace. U více shod se
zobrazí nejednoznačnost; nejvýše 30 návrhů na zprávu, ale také skutečný počet shod.
**Nic se nepřiřazuje samo**, ani při jediné shodě. Potvrzení znovu ověří kandidáta
vůči aktuálním datům a uloží ruční rozhodnutí s důvodem, adresou a použitým oknem.

Ruční přiřazení, přesun, odpojení i odmítnutí návrhů mají přednost. Otevření
**Přiřadit mail** či **Změnit přiřazení** výslovně znovu načte aktuální návrhy
i po předchozím ručním rozhodnutí; jejich nové potvrzení aktualizuje stejný
záznam přiřazení. Běžné načtení nebo staré potvrzovací tlačítko ruční rozhodnutí
nepřepisuje. Vyhledávání rezervace podporuje jméno, e-mail i datum. Návrhy nejsou uložená
automatická pravidla a jejich odmítnutí neovlivní jiné zprávy či doménu.

Tlačítko **Nesouvisí s rezervacemi** označí nepřiřazenou zprávu jako irelevantní.
Zpráva zůstane uložená, ale zmizí z nepřiřazených včetně hledání; opakovaný import
ani nový průchod ji nevrátí a návrhy se pro ni nenabízejí. Akce nikdy potají
neodpojí mezitím přiřazenou zprávu. Hromadný přehled irelevantních zpráv ani návrat
příznaku v UI zatím není; explicitní kontextové `assign_message/3` může zprávu
znovu přiřadit a příznak zruší. E-mail ve schránce se nezmění.

Migrace `20261202190000_index_correspondence_contact_email.exs` přidává index
normalizované adresy hosta; `20261202200000_add_correspondence_irrelevance.exs`
přidává příznak irelevance k ručnímu rozhodnutí a omezení, že irelevantní zpráva
nemůže být zároveň přiřazená k rezervaci. Před nasazením aplikovat migrace.
Návrhy všech nejvýše 20 zpráv stránky načítá jeden společný SQL dotaz, bez těl zpráv
a bez dotazů v cyklu vykreslování. Potvrzení je chráněné zámkem zprávy a existujícím
admin PINem. Automatické přiřazování a OpenAI zůstávají dalšími
etapami; doménové návrhy popisuje následující rozšíření.

### Kompaktní kontrola návrhů

Ve výchozím zobrazení vláken se návrhy zobrazují přímo u jednotlivých zpráv,
včetně odeslaných, a také v celé poště. **Přiřadit mail** je přímo v liště zprávy;
u již přiřazené zprávy je na stejném místě **Změnit přiřazení**. Není nutné přepínat
na jednotlivé zprávy ani otevírat nabídku dalších možností.

**Přiřadit vlákno** (také **Přiřadit** v jeho řádku) otevře návrhy a ruční hledání.
Po výběru rezervace přiřadí všechny právě nepřiřazené relevantní zprávy daného
vlákna, i za první stránkou. Již přiřazené zprávy u jiných pobytů i irelevantní
zprávy ponechá beze změny. Dříve ručně odpojenou zprávu lze touto výslovnou akcí
znovu přiřadit. Potvrzený návrh pro dokončený pobyt je povolený; běžné ruční
hledání si zachovává omezení na upcoming/active pobyty.

Návrhy celého vlákna vycházejí ze všech zpráv bez předchozího ručního rozhodnutí,
nikoli jen z aktuálně zobrazených dvaceti. Nabízejí nejvýše 30 různých rezervací,
seřazených přednostně podle přesné adresy. Výběr rezervace přiřadí všechny
nepřiřazené zprávy, ne pouze zprávy, ze kterých návrh vycházel. Jde o jednorázovou
ruční akci; později importované zprávy se samy nepřiřadí.

Hromadné přiřazení uzamkne vlákna a zprávy, ověří viditelnost konverzace i aktuální
platnost rezervace a návrhu a uloží změny jedním INSERT SELECT s upsertem
v transakci. Neprovádí dotaz ani zápis pro každou zprávu zvlášť. Obsah a přečtenost
zůstávají zachované. Návrhy stránky i návrhy celého vlákna jsou hromadné dotazy.

V pomocném pohledu **Jednotlivé zprávy** jsou návrhy aktuální stránky v samostatném seznamu nad ostatní nepřiřazenou poštou,
každá zpráva jen jednou. Jediný kandidát je uveden přímo; při více shodách zvolte
pobyt a potom potvrďte tlačítkem ✓. Tlačítko × odmítne návrhy pro danou zprávu a
ponechá ji mezi ostatními nepřiřazenými. Důvod je v nápovědě informační ikonky ⓘ.
Kliknutím na předmět se načte text zprávy. Nabídka ⋮ zachovává označení irelevance.
Ikonová tlačítka mají title i aria-label. Vyhledávání a stránkování nadále platí
pro celý přehled; počet v záhlaví návrhů se týká právě zobrazené stránky.


### Návrhy podle školní nebo organizační domény

Pokud se liší konkrétní adresa, ale protistrana a kontaktní host rezervace mají
stejnou celou doménu za zavináčem, může vzniknout také doménový návrh. Platí stejné
časové okno, směr, omezení rezervací i ochrana ručních rozhodnutí. Výjimkou jsou
veřejné/spotřebitelské a jednorázové domény, jejich subdomény a vlastní domény
aplikace. Například ucitel@zs-skola.cz může navrhnout pobyt kontaktu vedeni@zs-skola.cz;
jiny@gmail.com nemůže navrhnout kontakt@gmail.com pouhou doménou. Přesná shoda celé
adresy na Gmailu či Seznamu nadále funguje.

Přesné adresy se řadí před doménové shody. Důvod pod ikonkou ⓘ rozlišuje slabší
doménové vodítko a uvádí konkrétní doménu; po výběru jiného kandidáta se přepočítá.
Potvrzení klasifikaci znovu ověří a uchová v ručním důvodu. Neznámá doména není
důkaz vlastnictví školy. Všechna tato přiřazení proto dál vyžadují ruční potvrzení.
Doména se porovnává přesně, neslučují se různé subdomény škol podle společného
rodiče. Poskytovatel MX se nezjišťuje — vlastní školní doména hostovaná u Google,
Microsoftu či Seznamu není veřejnou schránkovou doménou jen kvůli hostingu.

Migrace `20261202210000_add_correspondence_domain_suggestions.exs` aditivně zakládá
indexovanou lookup tabulku 35 300 domén, normalizační a klasifikační SQL funkce a
index domény kontaktu. Všechny návrhy stále používají jeden hromadný dotaz, ne
samostatné síťové či databázové dotazy pro každou zprávu nebo doménu. Bez nových env
proměnných. Seznam je verzovaný snapshot, nikoli síťová závislost za běhu či při
nasazení. Licence, digest, zdroje českých doplňků a postup aktualizace jsou v
[priv/correspondence/README.md](../../priv/correspondence/README.md).


## Lokální nepřečtenost a rychlý vstup do pošty

Migrace `20261202220000_add_local_mail_read_state.exs` zavádí přečtenost sdílenou
celou obsluhou za admin PINem. Nemá vazbu na serverový IMAP `\Seen`; čtení ani
explicitní označení zprávy v aplikaci nemění schránku nebo její příznaky.

Migrace uloží jednorázový okamžik aktivace. Dosud uložené zprávy jsou přečtené.
Nově importované příchozí zprávy s INTERNALDATE od tohoto okamžiku včetně jsou
nepřečtené; starší historie je přečtená i při dodatečném rozšíření importu.
Při chybějícím INTERNALDATE se použije uložené datum zprávy. Odchozí pošta
nepřečtená není. Okamžik aktivace se při restartu či novém importu neposouvá.
Migraci spusťte před nasazením aplikace; nejsou potřeba nové proměnné prostředí.

Otevření seznamu ani sekce Komunikace zprávy neoznačí. Teprve **Číst zprávu**
zpřístupní text a označí danou zprávu za přečtenou pro všechny. Explicitně lze
zvolit **Označit přečtené** nebo **Označit nepřečtené**. Stav patří k logické zprávě,
takže kopie ve složkách, opakovaný import, UIDVALIDITY ani změna přiřazení ho
nepřepisují. Irelevantní a odchozí zprávy se do odznaku nepřečtených nezahrnují.

Ze seznamu rezervací vede **Komunikace** přímo do rozbalené sekce pobytu a návrat
zachová filtry seznamu. Seznam i hlavní přehled nabízejí **Pošta**, globální
**Nepřečtené** (otevře filtr), **Nepřiřazené** a **Synchronizovat nyní**. Globální
počty se počítají ze všech relevantních zpráv, nikoli jen z aktuální stránky.
Přehled pošty umožňuje kombinovat filtr nepřečtených s hledáním; přečtený otevřený
text zůstane dostupný do dalšího obnovení seznamu. Celá pošta je na
`/admin/correspondence?scope=all`, nepřečtené na
`/admin/correspondence?scope=all&unread=true`, původní cesta zůstává nepřiřazeným.

Rychlá synchronizace zařazuje stejné unikátní úlohy jako dosavadní přehled,
nevytváří import pro každou rezervaci. Stav fronty, běh, opakování, chyby a čas
poslední úspěšné dávky se obnovují každé 3 sekundy, stejně jako odznaky. Po změně
přečtenosti se místní počty obnoví ihned a ostatní otevřené přehledy při dalším tiku.
Počty používají jeden hromadný dotaz pro rezervace a jeden pro globální souhrn;
zdrojové výskyty se do nich nespojují. Stávající tři dotazy stavu synchronizace
zůstávají hromadné. Bez přístupu přes PIN nejsou dostupné ani nové filtry a akce.


## Konverzační vlákna

Pošta i komunikace u rezervace používají společný dvoupanelový přehled: seznam
konverzací vlevo a otevřené vlákno vpravo. Pod 1024 px se po výběru zobrazí detail
přes celou šířku; šipka zpět vrátí seznam i zaměření na vybraný řádek. Seznam a
detail mají vlastní posouvání. Komunikace u rezervace zabírá šířku obou sloupců.
Nepřečtené zprávy označuje tečka a vybrané vlákno barevný okraj. Ikony mají
přístupné názvy a krátké nápovědy. Stav vyřízení a připomínku lze změnit v seznamu
i v detailu; přiřazení a opravy seskupení jsou pod dalšími možnostmi zprávy.

Synchronizace, doplnění hlaviček a chyby jsou ve sbaleném panelu **Schránka a
synchronizace** pod poštou. Běžné čtení nevyžaduje otevření tohoto panelu.

Po migraci `20261202230000_add_correspondence_conversations.exs` je výchozí
zobrazení pošty i komunikace u rezervace po vláknech. Řádek ukazuje účastníky,
předmět, poslední aktivitu, krátký náhled a počty zpráv/nepřečtených. Souhrn je za
celou relevantní konverzaci. Přiřazené rezervace jsou v řádku vlákna i jeho záhlaví
uvedené názvem a termínem jako odkazy na komunikaci pobytu. Při více přiřazených
pobytech se zobrazí všechny, bez duplicit za jednotlivé zprávy;
v detailu pobytu či nepřiřazených se otevřou jen zprávy odpovídající rozsahu.
Celou konverzaci otevřete v **Pošta**. Irelevantní zprávy zůstávají skryté.

Seskupení využívá jednoznačné Message-ID, In-Reply-To a References. Migrace
`20261202235000_group_correspondence_by_subject.exs` navíc automaticky propojí
dosavadní i nově importované zprávy podle shodného předmětu a kontaktu. Předmět
se porovnává bez velikosti písmen, nadbytečných mezer a opakovaných úvodních
`Re:`, `Fw:`, `Fwd:`, `Aw:`, `Wg:`, `Odp:`, `Př:`, `Sv:`, `Vs:` včetně `Re[2]:`.
Prázdné předměty a předměty delší než 512 znaků nejsou podkladem tohoto seskupení.
Kontakt je u příchozí zprávy odesílatel, u odeslané příjemci; musí se shodovat
alespoň jedna adresa. Samotná společná adresa naší schránky tak nespojí příchozí
poštu různých hostů. Pro propojení podle předmětu může být mezi zprávami nejvýše
30 dnů, navazující komunikace může trvat déle. Hlavičky odpovědí tento časový
limit ani shodný předmět nevyžadují. Ručně upravené konverzace se podle předmětu
automaticky neslučují. Zprávy s kolizním identifikátorem nebo odkazem na něj se
také podle předmětu nepropojují.

Chybějící rodič se může připojit po pozdějším importu. Kolize Message-ID jsou označené k ruční kontrole
bez zahazování odlišného obsahu. Hlavičky jsou velikostně omezené a zachovává se
velikost písmen identifikátoru; nevěrohodné identifikátory se nepoužijí.

Otevření vlákna nepřečte jeho skryté zprávy. Konverzace je od nejstarších zpráv,
po 20 na stránku. **Přejít na první nepřečtenou** přesune na její stránku a konkrétní
zprávu, ale text neotevře. Přečtení se zaznamená až přes **Číst zprávu**, případně
samostatnou explicitní akcí. **Označit zobrazení konverzace přečtené** zahrne všechny
příchozí zprávy odpovídající tomuto přehledu i mimo aktuální stránku. Přečtenost
neznamená vyřízení dotazu. Citace zůstávají dostupné v plném prostém textu.

Při chybném seskupení použijte u zprávy **Oddělit do nového vlákna**. Sloučení je
v otevřené konverzaci pod **Opravit seskupení**: vyhledejte cíl a klikněte na
**Sloučit s…**. Akce mění pouze seskupení, nikoli text, přiřazení k pobytu, irelevanci
nebo přečtenost. Ručně oddělené konverzace import znovu nespojí. Původní jednotlivý
přehled s kompaktními návrhy zůstává pod **Zprávy jednotlivě a návrhy přiřazení**.

### Doplnění hlaviček starších zpráv

Původní migrace ponechala dosavadní zprávy v samostatných konverzacích. Migrace
seskupení podle předmětu je hromadně propojí bez stahování ze serveru; nevyžaduje
ruční spouštění dávek. Pro další vazby podle hlaviček pod synchronizací otevřete
**Doplnit vlákna starší pošty** a spusťte **Doplnit hlavičky starší pošty**.
Jedno spuštění načte nejvýše 20 nedoplněných zpráv v každé povolené složce. Pro
pokračování spusťte další dávku; nevzniká automatický neomezený historický import.
Stav běhu je ve stejném přehledu Obanu jako běžná synchronizace. Úlohy obou režimů
mají oddělenou unikátnost, ale stejný zámek složky a čtecí IMAP adaptér.

Doplňování načítá pouze dostupné úspěšné zdrojové výskyty v aktuální UIDVALIDITY.
Staré UID se v nové generaci nepoužije. Zprávu doplní jen po ověření původního
obsahového otisku. Těla, původní otisky, přiřazení, irelevance, přečtenost, kurzor
importu ani stav schránky se nepřepisují. Souhrn vlákna ukazuje počet nedoplněných
hlaviček a počet těch, které nešlo bezpečně ověřit. Nedostupné nebo změněné zdroje
se přeskočí; **Zkusit nedostupné hlavičky znovu** je znovu zpřístupní pro omezenou
dávku. Zprávy bez dostupného serverového výskytu se mohou propojit podle předmětu
a kontaktu, případně je lze seskupit ručně. Nejsou potřeba nové proměnné prostředí.

Migraci seskupení podle předmětu spusťte před nasazením aplikace. Používá hromadný
přepočet konverzací a index na normalizovaný předmět a datum. Nemění obsah zpráv,
přiřazení, přečtenost ani stav synchronizace. Stavy vyřízení a připomínky slučuje
stejně jako aplikace: přednost má čekání na naši odpověď, potom čekání na hosta;
zachová nejbližší připomínku, ale již viditelné aktivní vlákno neodloží.
Její rollback odstraní pomocné SQL
funkce a index, ale již sloučená vlákna nerozdělí (nelze bezpečně zrekonstruovat
pozdější ruční opravy). Požadované chybně spojené zprávy oddělte v UI.

Přehled používá jeden agregovaný SQL dotaz, stránka konverzace jeden metadata
dotaz a návrhy přiřazení nadále jeden společný dotaz. Text se dotazuje jednotlivě
jen na výslovné otevření; nevzniká dotaz pro každý řádek při vykreslování seznamu.
Migraci spusťte po migraci lokální přečtenosti a před nasazením nové aplikace.


### Identifikace zpráv, které nelze načíst

Migrace `20261202233000_add_mail_error_headers.exs` doplňuje do chybového výskytu
omezený náhled odesílatele a předmětu. Přehled chyb je ukazuje vedle složky, UID a
kategorie. Hlavičky se zpracují nezávisle na chybě těla MIME; podporují stejné běžné
znakové sady a MIME encoded words. Při nečitelném kódování zůstane bezpečný původní
text hlavičky, nikoli odhad adresy nebo předmětu. Pokud údaj chybí, UI výslovně
uvede, že není dostupný.

U zprávy odmítnuté kvůli velikosti se navíc přes čtecí
`BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)]` načte nejvýše 16 KiB hlaviček. Tělo ani
přílohy takové zprávy se nestahují. U chyby dekódování se použije pouze úvodní
hlavičková část již načtené zprávy; tělo se do diagnostiky neukládá. Náhled má
nejvýše 512 znaků na údaj, zbaví se řídicích znaků a vykresluje se escapovaně.
Nejde o ověření identity odesílatele. Hlavičky se nezapisují do provozních logů.

U dosavadních chyb klikněte na **Zkusit znovu**: pokud je původní výskyt ještě
dostupný ve správné UIDVALIDITY, doplní se hlavičky nebo se zpráva úspěšně načte.
Úspěšný pokus chybové náhledy vyčistí. Nedostupnou nebo smazanou zprávu ani staré
UID v nové generaci schránky nelze takto zpětně identifikovat. Stavový přehled dál
používá stejné tři hromadné SQL dotazy, bez nových dotazů pro jednotlivé chyby.
Bez nových proměnných prostředí; migraci spustit před nasazením aplikace.

### Skrývání chyb zpráv

Migrace `20261203000000_add_mail_error_visibility.exs` přidává trvalé a vratné
skrytí chybových výskytů. V panelu chyb lze skrýt jednotlivou chybu nebo všechny
aktuální chyby schránky včetně těch mimo zobrazených 30 výsledků. Přes
**Zobrazit skryté chyby** je lze jednotlivě nebo hromadně obnovit. Volba je společná
pro obsluhu a zachová se po opětovném otevření pošty. Nevztahuje se na jiný účet
nebo složky mimo konfiguraci synchronizace.

Skrytí nemění chybu, UID, čas výskytu, kurzor ani stav importu. Počty chyb stále
zahrnují i skryté výskyty; panel odlišuje jejich viditelnost. Nový výskyt nebo
změněná kategorie chyby se zobrazí, stejně jako výskyt po výslovném **Zkusit znovu**.
Nejde o odstranění zprávy ani o potvrzení úspěšného načtení. Dotazy přehledu
zůstávají tři hromadné SQL dotazy; skrytí všech chyb je jeden hromadný UPDATE.
Migraci spustit před nasazením aplikace; bez nových proměnných prostředí.

## Vyřízení konverzací a připomenutí

Migrace `20261202234000_add_conversation_workflow.exs` přidává sdílený stav
konverzace **Čeká na naši odpověď / Čekáme na hosta / Vyřízeno**, termín připomenutí,
čas a původ posledního rozhodnutí. Spustit před novou aplikací; žádná nová env
proměnná ani další Oban fronta. Dosavadní konverzace začnou jako Vyřízeno.
Přečtenost zůstává samostatná na zprávách a její dosavadní aktivace se nemění.

Migrace jednou uloží samostatný pevný okamžik aktivace vyřizování. Nová logická
příchozí zpráva s INTERNALDATE od tohoto okamžiku včetně (při jeho absenci datum
zprávy) nastaví Čeká na naši odpověď a zruší připomenutí, také u vyřízeného vlákna.
Starší dodatečně importovaná historie, deduplikované kopie, nová UIDVALIDITY ani
backfill toto pravidlo znovu nespustí. Odchozí import stav nemění; Čekáme na hosta
nastaví obsluha ručně. Irelevantní zprávy se do práce ani připomenutí nepočítají;
prázdná konverzace nebo konverzace jen s irelevantní poštou nevytváří práci.

U řádku konverzace rozbalte **Vyřízení**. Stav platí pro celou konverzaci i tehdy,
když detail pobytu zobrazuje jen část jejích zpráv. Připomenutí lze nastavit u
nevyřízené konverzace, změnit zadáním nového termínu nebo explicitně zrušit.
Zadává i zobrazuje se Europe/Prague; neexistující a dvojznačné časy při změně
letního času aplikace odmítne. Uložení vyžaduje budoucí čas. Vyřízení připomenutí
zruší. Původ `manual_admin_pin` znamená obsluhu za společným PINem, nikoli identitu
konkrétního pracovníka. Uchovává se poslední rozhodnutí, nejde o úplný audit.

Odložení zachová pracovní stav, ale do termínu vyloučí konverzaci z počtů a filtrů
čekající práce. Zůstává dostupná v **Vše** a **Odložené**. Po termínu se objeví zpět
ve svém stavu a ve filtru **Připomenutí**, dokud obsluha termín nezruší, nezmění
nebo konverzaci nevyřídí; nová příchozí zpráva jej rovněž zruší. Jde o návrat do
pozornosti v administraci, neposílá se další e-mail ani systémová notifikace.
Termín v databázi je jediná autorita: splatnost vyhodnocují dotazy i po restartu,
bez závislosti na workeru a bez vytváření dalších záznamů při retry. Otevřený
přehled obnovuje stavy a splatnost přibližně po 3 sekundách.

Sloučení, včetně automatického propojení hlavičkami, zachová nejvyšší prioritu:
Čeká na naši odpověď, potom Čekáme na hosta, potom Vyřízeno. U aktivních konverzací
zachová nejbližší připomenutí; pokud některá aktivní konverzace nemá odložení,
výsledek se neodloží. Splatné připomenutí zůstává splatné. Rozdělení kopíruje stav
a termín do nového vlákna a ponechá je i původnímu. Prázdné a pouze irelevantní
konverzace se při spojování stavů ignorují. Přiřazení a hranice zpráv se nemění.

Globální souhrn stále tvoří jeden SQL dotaz, nyní s počty unikátních relevantních
konverzací podle stavu, odložení a připomenutí. Seznam vláken používá stejný jediný
stránkovaný agregovaný dotaz doplněný o stav a filtr; žádné dotazy na jednotlivé
řádky. Kompaktní odkazy v nadpisech mají počty, nápovědu a přístupné popisky.


## Koncepty odpovědí a šablony

**Odpovědět** u zprávy i vlákna otevře sdílený koncept. Vlákno použije svou
nejnovější relevantní zprávu v aktuálním rozsahu. Komu, Kopie, předmět, text i podpis
lze upravit. Změny se ukládají do databáze; potvrzuje je stav **Uloženo**. Zavření
koncept zachová a **Zahodit** jej samostatně odstraní po potvrzení. Po reloadu či
přerušení spojení lze uložený koncept znovu otevřít. Dosud serverem nepotvrzené
změny při výpadku spojení nejsou uloženým konceptem. Souběžná stará úprava ani
zahození nepřepíše novější verzi; lokální text zůstane v editoru ke zkopírování.

Výchozí adresát je validní Reply-To, jinak odesílatel příchozí zprávy; u odchozí
zprávy její příjemci. **Odpovědět všem** je výslovná volba s kontrolou viditelných
To/Cc. Konfigurovaná adresa odesílání, IMAP uživatelská adresa a odchozí sender alias
se vynechávají. Historický import nerozlišoval To/Cc a nezachovával Reply-To;
editor na neúplné hlavičky upozorní. **Doplnit hlavičky starší pošty** nyní v dávkách
nejvýše 20 doplní i tato chybějící metadata u již seskupených zpráv, pokud ověří
původní obsahový otisk. Uložené hodnoty, obsahové otisky a ruční rozhodnutí nemění.

Šablony pro příjezd, počty, stravování a kontakt nahrazují text až po potvrzení.
Datum se bere pouze z přiřazeného pobytu zdrojové zprávy. Chybějící fakta zůstávají
jako `{{proměnné}}` a editor žádá jejich doplnění. Podpis je editovatelný a ukládá
se spolu s konceptem. Odesílání je dostupné samostatným kliknutím na **Odeslat**, pokud je zapnuté SMTP; bez dalšího potvrzovacího dialogu.
Koncept ani zařazení do fronty nemění stav vyřízení.

Migrace `20261203010000_add_correspondence_drafts.exs` přidává tabulku konceptů,
optimistický zámek a odpovědní metadata zpráv. Spustit před aplikací; bez nových env
proměnných. Koncepty obsahují pracovní text, proto podléhají stejnému PINu,
zálohám a přístupovým pravidlům jako místní pošta. Přehledy nemají nové dotazy
na jednotlivé řádky; editor se dotazuje až na vyžádání, bez těl zdrojových zpráv.

Transport používá SMTP stejné schránky. Ostrý test potvrdil odesílání, ale vyvrátil
původní předpoklad automatické serverové kopie. Nové odpovědi proto mají oddělené
uložení přes IMAP APPEND do nakonfigurované Odeslané pošty; postup je níže. Zadavatel nemá
izolovaný účet a schválil implementaci s falešným transportem; skutečné spojení,
identitu a serverovou kopii ověří sám kontrolovaným testem na ostré schránce.
To neblokuje implementaci ani odevzdání PR.


## Odesílání odpovědí přes SMTP

Odesílání odpovědí je oddělené od dosavadní rozesílky přes Resend i od čtecího IMAP
importu. V Coolify zapněte a nastavte:

| Proměnná | Význam / výchozí hodnota |
| --- | --- |
| `MAILBOX_SMTP_ENABLED` | `true` zapne odpovědi; jinak je Odeslat neaktivní. |
| `MAILBOX_SMTP_HOST` | SMTP server schránky; povinný, bez výchozí produkční adresy. |
| `MAILBOX_SMTP_PORT` | `465` pro implicitní TLS; pro STARTTLS typicky `587`. |
| `MAILBOX_SMTP_SECURITY` | `ssl` (výchozí) nebo povinné `starttls`; bez nešifrovaného fallbacku. |
| `MAILBOX_SMTP_USERNAME` | Pokud chybí, použije `MAILBOX_IMAP_USERNAME`. |
| `MAILBOX_SMTP_PASSWORD` | Pokud chybí, použije `MAILBOX_IMAP_PASSWORD`. Heslo patří do secrets. |
| `MAILBOX_SMTP_FROM` | Adresa povolená/ověřená poskytovatelem. Výchozí je `MAILBOX_IMAP_USERNAME`, pokud je platnou e-mailovou adresou. |

Účet pro propojení kopií zůstává `MAILBOX_ACCOUNT_ID`. Samostatné SMTP přihlášení
nezakládá druhý importní účet. Neúplná konfigurace odpovědi vypne bez blokování
startu. Serverový certifikát i hostname se ověřují proti systémovým CA,
povolené jsou TLS 1.2/1.3, autentizace je povinná a MX vyhledávání vypnuté.
Změna From nebo účtu mezi zařazením a během zabrání odeslání; oprava hesla pro
stejnou identitu umožní explicitní opakování. Přihlašovací údaje nejsou v Oban args.

Před nasazením aplikovat migrace `20261203010000_add_correspondence_drafts.exs`
a `20261203020000_add_correspondence_outbox.exs`. Druhá přidává neměnný obsah
odpovědi, její stabilní Message-ID, stav a vazby na zdroj, koncept a místní odeslanou
zprávu. Nová Oban fronta `mailbox_replies` má dva workery; minutový reconciler
obnovuje chybějící úlohy a zviditelní přerušené pokusy. Rollback druhé migrace
odstraní outbox a jeho historii; již vytvořené logické odeslané zprávy ponechá.

**Odeslat** potvrzuje přesně zobrazené Komu, Kopii, předmět, text a podpis.
Odesílání přijímá holé ASCII adresy oddělené čárkou nebo středníkem, nejvýše 50;
SMTPUTF8 a adresy s display name nejsou v této verzi podporované. Prázdný text,
předmět, vložené hlavičky a nedoplněné proměnné odeslání odmítne. Unicode text
a předmět se MIME kódují. Příjemci se deduplikují i mezi To/Cc. Chybějící Cc se
v MIME vynechá. From je viditelné a pochází výhradně z konfigurace.

Potvrzení atomicky uloží přesnou MIME verzi, zmrazí koncept a vytvoří Oban úlohu.
Dvojklik nebo stará záložka vrátí stejný outbox. Text už zařazené odpovědi se
nemění. Po terminálním výsledku lze otevřít **Nová odpověď**; historie zůstane
zachovaná. Čekající nebo nejasný pokus nejprve vyžaduje vyřešení výsledku.
Stav a posledních 20 odpovědí na zvolenou zdrojovou zprávu jsou přímo v editoru,
aktualizují se při běžném tiku přehledu. Historie používá jeden SQL dotaz včetně
kontroly rozsahu a převodu času do Europe/Prague. Seznamy nemají nové dotazy pro
jednotlivé řádky. PIN i aktuální rozsah chrání zařazení, opakování a ruční uzavření.

| Stav | Význam a další postup |
| --- | --- |
| Ve frontě | Trvalý obsah a úloha; SMTP ještě nezačalo. |
| Odesílání | Worker zapsal výlučné převzetí před prvním síťovým požadavkem. |
| Přijato serverem | SMTP potvrdilo přijetí, případně je potvrdila shodná IMAP kopie či výslovně obsluha. Nejde o potvrzení doručení. |
| Neodesláno | Jednoznačné odmítnutí, konfigurace nebo obsluhou potvrzené neodeslání. **Zkusit znovu** odešle stejnou zmrazenou verzi po výslovném kliknutí, bez dalšího dialogu. |
| Nejasný výsledek | Timeout, přerušené spojení či worker nebo jiný neověřitelný výsledek. Nikdy se automaticky neopakuje. |

SMTP knihovna má `retries: 0`; worker nikdy znovu neposílá již převzatý pokus.
Oban retry po chybě DB může bezpečně dokončit pouze kroky před síťovým převzetím.
Každé ruční opakování má nové číslo pokusu, takže staré úlohy nemohou odeslat novou
verzi pokusu. Záznam Odesílání starší pěti minut se změní na Nejasný výsledek;
časový limit workeru jsou dvě minuty. Nejasný výsledek nejprve ověřte v Odeslané
poště nebo u poskytovatele pro dané adresáty, text a Message-ID. Pak lze
**Potvrdit přijetí**, nebo **Potvrdit neodeslání** a teprve poté zvolit nový pokus.
Samotná chybějící kopie neprokazuje, že SMTP zprávu nepřijalo. Ruční potvrzení má
původ `manual_admin_pin`, nikoli smyšlenou identitu pracovníka nebo SMTP potvrzení.
Bezpečné kategorie chyb neobsahují text, hesla ani úplnou serverovou odpověď.

Po přijetí vznikne místní odchozí zpráva ve vlákně zdroje, i u ručně seskupené
konverzace nebo zdroje bez Message-ID. Explicitní akce odpovědi převezme jen tehdejší
ruční přiřazení zdrojové zprávy; nepoužívá návrhy ani přiřazení jiného pobytu ve
stejném vlákně. Přečtenost původní zprávy a stav vyřízení se nemění. Message-ID,
In-Reply-To a omezená References jsou uložené v neměnné MIME verzi. MIME se při uložení kopie nemění. Odeslaná pošta musí být správně nakonfigurovaná
v `MAILBOX_SENT_FOLDER`. **Kopie uložena na server** znamená potvrzený APPEND;
**Kopie ověřena** navíc potvrzuje přesné načtení při hledání nebo běžném importu.

Import propojí kopii jen při shodě Message-ID i původního dekódovaného obsahového
otisku. Pokud kopie dorazí ještě během SMTP nebo po nejasném výsledku, ověří přijetí
bez nového odeslání. Opožděná přesná kopie má přednost i před ručním potvrzením
neodeslání a zastaví dosud nezačatý nový pokus. Opakování importu, druhá UID nebo nová UIDVALIDITY nevytvářejí
druhou logickou zprávu a nepřepisují pozdější ruční odpojení/přesun. Změněný obsah
se stejným Message-ID zůstane samostatně k ruční kontrole. Kopie, kterou poskytovatel
změní (například přidáním patičky), se tedy nesloučí pouhou shodou ID. Import zůstává
průběžný a čtecí: vzdálené smazání nikdy nemaže místní zprávu.

Pro první ostré ověření po nasazení zvolte jednu zprávu a vlastní testovací adresu,
zkontrolujte zobrazené Od/Komu/Kopii, odešlete jedinou odpověď a porovnejte přijetí,
vlákno a kopii na serveru. Spusťte běžnou synchronizaci a ověřte **Kopie ověřena**
bez druhé zprávy. Skutečné odeslání provede zadavatel; vývojové testy používají
výhradně falešný SMTP klient a IMAP adaptér.


## Uložení kopie do Odeslané pošty přes IMAP

Ostré ověření zadavatelem: SMTP funguje, poskytovatel ale kopii automaticky
neukládá. SMTP přijetí a uložení do schránky jsou dvě samostatné operace. Nové
odpovědi proto po potvrzeném SMTP přijetí dostanou vlastní úlohu pro uložení kopie.
Chyba připojení, kvóta nebo ztracené potvrzení kopie nikdy nevolají SMTP znovu
ani nemění **Přijato serverem** na chybu odesílání. Výsledek SMTP se commituje před
zařazením kopie; poruchu její fronty opraví minutový reconciler.

Postup odpovídá [RFC 9051, APPEND](https://www.rfc-editor.org/rfc/rfc9051.html#section-6.3.12):
po kontrole existující kopie se odešle přesná zmrazená MIME zpráva synchronizovaným
literálem, s příznakem `\Seen` a INTERNALDATE podle potvrzení SMTP. Byte size se počítá
v oktetech, před přenosem dat se čeká na `+`. Chybějící složka se nevytváří; serverové
NO/BAD se vrátí jako chyba kopie. Potvrzení s `APPENDUID` uchová UIDVALIDITY a UID;
server bez UIDPLUS může potvrdit úspěch bez nich. Vyhledání podle identifikátoru
je podle [RFC 4315](https://www.rfc-editor.org/rfc/rfc4315.html#section-3) záložní cestou,
přičemž Cozy navíc vždy ověřuje i původní obsahový otisk.

Nová nepovinná konfigurace:

| Proměnná | Význam |
| --- | --- |
| `MAILBOX_SENT_COPY_MODE` | Výchozí `imap`: Cozy ukládá nové potvrzené odpovědi. `server`: ukládání má na starosti poskytovatel a Cozy jen čeká na import. |

Žádné nové přihlašovací údaje nejsou potřeba. Použijí se existující
`MAILBOX_IMAP_HOST`, port, uživatel, heslo a `MAILBOX_SENT_FOLDER`. IMAP uživatel musí
mít právo do této existující složky zapisovat. Název je přesný serverový název,
u ne-ASCII podle dosavadní konfigurace modified UTF-7; aplikace nehádá přeložené
jméno klienta ani nevytváří další složku Sent. Hostitel, účet a cílová složka se
zaznamenají, aby retry nemohl bez kontroly přejít do jiné schránky. Režim se ukládá
ke konkrétní odpovědi; změna proměnné ovlivní nově vytvářené odpovědi. Režim `server`
použijte jen tehdy, když poskytovatel kopii skutečně vytváří, aby nevznikaly kopie
od dvou nezávislých zapisovačů.

Ukládání používá stejné ověřené TLS jako import, ale je samostatnou explicitní
zapisovací cestou. Nezávisí na importním cutoffu nebo běžícím periodickém importu.
Běžná synchronizace stále používá EXAMINE, UID SEARCH a BODY.PEEK; nikdy sama
nevolá APPEND, STORE, CREATE, EXPUNGE ani mazání. Zápis kopie neoznačí původní
příchozí zprávu za přečtenou. Po uložení se podle aktivní importní konfigurace
zařadí běžný import pouze Odeslané pošty, bez posunu nebo resetu kurzoru.

Stav kopie je vidět u přijaté odpovědi v editoru, i když je otevřený z jejího již
odeslaného místního záznamu. Zůstává součástí jednoho dotazu na historii, bez N+1:

- **Ukládání kopie**: čeká nebo právě kontroluje/zapisuje.
- **Kopie uložena na server**: server potvrdil APPEND. Běžný import později doplní
  výskyt ke stejné místní zprávě.
- **Kopie ověřena**: přesný Message-ID i obsah byly načtené ze serveru.
- **Kopii se nepodařilo uložit**: bezpečná chyba bez nejistého zápisu; **Uložit kopii**
  zopakuje pouze uložení po kontrole existence, nikoli SMTP.
- **Uložení kopie nejasné**: mohla se uložit, ale chybí potvrzení. **Ověřit kopii**
  pouze hledá a čte, nikdy nezapisuje. Další výslovné uložení je dostupné až po pěti
  minutách od nejistého zápisu a opět nejprve hledá existující kopii.

APPEND nemá standardní idempotency key ani společnou transakci s místní DB.
Před každým zápisem proto proběhne UID SEARCH podle Message-ID a BODY.PEEK
nejvýše 20 kandidátů jednotlivě, s limitem 23 MB raw MIME. Přesná kopie se použije bez zápisu; konfliktní,
nečitelný nebo příliš početný výsledek zápis zablokuje. Hledání nepovažuje substring
hlavičky ani shodné ID s jiným obsahem za ověřenou shodu. Dva workery nemohou
současně převzít stejný pokus. Před APPEND se uloží možnost vzdáleného zápisu;
pád po něm vede jen k ověřování. Přerušená kontrola před zápisem se smí bezpečně
obnovit. Automatické ověřování nejistého výsledku je omezené na pětiminutové
intervaly a nikdy nepřejde v nový APPEND jen proto, že hledání nic nenašlo.

Slepé opakování po timeoutu by mohlo vytvořit duplicitu. U ručně potvrzeného dalšího
zápisu nelze při předchozím nejasném výsledku zcela vyloučit opožděné dokončení
serveru; UI to při potvrzení uvádí. Totéž platí pro současné ukládání jiným klientem
či poskytovatelem, které místní zámek nemůže serializovat. Tento mechanismus
zabraňuje běžným duplicitám a odmítá automatické neověřené opakování, neslibuje
nerealizovatelnou atomickou transakci přes SMTP, IMAP a PostgreSQL.

Nasazení vyžaduje migraci `20261203030000_add_sent_copy_workflow.exs`. Nové údaje
jsou aditivní; původní zprávy, raw MIME, odesílací stavy, přiřazení a přečtenost
se nemění. Starší odpovědi zůstanou v režimu `server` a migrace je sama na server
nezapisuje. Pokud jejich kopie chybí, otevřete odpověď a použijte **Uložit kopii**.
Již ověřené kopie zůstanou ověřené. Rollback odstraní stav a indexy ukládání kopií,
ale zachová SMTP historii a místní zprávy; vzdálené kopie nemaže.

Po nasazení stačí odeslat jednu odpověď na vlastní adresu a ověřit, že přibyla
v serverové Odeslané poště. Pak spusťte běžnou synchronizaci: musí zůstat jedna
logická místní zpráva s původním přiřazením. Smazání vzdálené kopie nadále nemaže
místní zprávu a uložená kopie se kvůli smazání automaticky nevytváří znovu.

## Kontakty hostů, označení konceptů a nové e-maily

V seznamu konverzací je hlavní předmět. Pod ním jsou protistrany: u příchozí pošty
odesílatelé, u odchozí příjemci. Vlastní adresa z pole Komu příchozí zprávy se
v tomto souhrnu nevypisuje. Jednoznačná shoda e-mailu s aktivním hostem (bez rozlišení
velikosti písmen) zobrazí jeho jméno; více shod vyžaduje ruční volbu. Jinak se použije
jméno z hlavičky, případně samotná adresa. Detail zprávy nabízí **Propojit s hostem**:
vyhledání existujícího hosta nebo vytvoření nového s upravitelným jménem a pevnou
adresou ze zprávy. Ruční propojení platí pro tuto adresu i v dalších zprávách;
nemění hlavní e-mail existujícího hosta ani přiřazení zprávy k rezervaci. Smazaní
hosté se při hledání a zobrazování propojení vynechávají.

Vlákno i zpráva mají příznak **Rozepsaný koncept**, dokud koncept není zařazený
k odeslání. Odpověď z vlákna přednostně otevře existující editovatelný koncept
v aktuálním rozsahu, i když od jeho uložení přibyla novější zpráva. Příznaky jsou
součástí stávajících seznamových dotazů; jména a ruční propojení se načítají dvěma
hromadnými dotazy na stránku, bez dotazů pro jednotlivé řádky.

**Nový e-mail** je dostupný v přehledu pošty i v komunikaci rezervace, v zobrazení
vláken i jednotlivých zpráv. U rezervace předvyplní hlavní e-mail hosta a při přijetí
SMTP uloží explicitní vazbu odchozí zprávy na tuto rezervaci. Globální přehled má
jeden společný samostatný koncept; každá rezervace má svůj vlastní. Zavření i reload
koncept zachovají, **Zahodit** jej odstraní. Po ukončeném pokusu lze otevřít další
nový e-mail, historie předchozích pokusů zůstane zachovaná.

Nový e-mail podporuje Komu, Kopii, předmět, prostý text, podpis a přílohy (viz níže); bez skryté
kopie. Nemá zdrojovou zprávu ani odpovědní hlavičky In-Reply-To/References. Používá
stávající SMTP outbox, kontrolu souběhu, neměnnou MIME verzi, řešení nejasného
výsledku a IMAP kopii v Odeslané poště. Odeslání vyžaduje stejné výslovné kliknutí na **Odeslat** jako odpověď, bez dalšího dialogu. PIN ochrana i nastavení SMTP zůstávají stejné.

Před nasazením aplikovat migraci `20261203040000_add_mail_contacts_and_compose.exs`.
Přidává vazby adres na hosty, index pro hledání hostů a vazbu samostatného konceptu
na rezervaci; u konceptu a outboxu umožňuje chybějící zdrojovou zprávu. Bez nových
env proměnných. Rollback vyžaduje nejprve vyřešit samostatné koncepty a jejich outbox;
neodstraňujte historii již odeslaných zpráv kvůli návratu ke starší aplikaci.

## AI návrh odpovědi (etapa 5)

AI je volitelný pomocník v existujícím editoru konceptu odpovědi. U samostatného
nového e-mailu bez zdrojové konverzace se nenabízí. SMTP ani ukládání kopie
z #183/#184 nemění. Pro zapnutí v Coolify:

| Proměnná | Význam |
| --- | --- |
| `MAILBOX_REPLY_AI_ENABLED` | Výchozí `false`; `true` zpřístupní návrhy při platné konfiguraci. |
| `OPENAI_API_KEY` | Stávající sdílený klíč OpenAI, pouze v secrets. |
| `MAILBOX_REPLY_AI_MODEL` | Výchozí `gpt-5.4-mini`, lze změnit nezávisle na vytěžování dokladů. Model musí podporovat Responses API a strict JSON schema. |

Obsluha volitelně zadá záměr a klikne **Navrhnout odpověď**. Aktuální ruční text
se nejprve uloží. Generování běží asynchronně, nejvýše jeden požadavek na otevřený
editor; dál lze upravovat i ručně odeslat. API používá `store: false`, bez nástrojů,
bez automatických HTTP retry, s connect timeoutem 10 s a receive timeoutem 45 s.
Nejde o účetní limit nákladů: souběžná okna mohou generovat samostatně. Opakování
je výslovná ruční akce a může být zpoplatněno. Výstup má limit 3000 tokenů.

Kontext se načítá pouze na kliknutí, nikoli při vykreslování řádků. Jeden omezený
SQL dotaz vybere zdrojovou zprávu a nejvýše sedm nejnovějších dalších zpráv stejného
vlákna a stejného přiřazení (u nepřiřazené zprávy pouze nepřiřazené). Irelevantní
zprávy a zprávy jiného pobytu se nepředávají ani ve společném vlákně. Zdrojová
zpráva se zahrne i mimo poslední stránku. Z každé zprávy se předává směr, datum,
nejvýše 200 znaků předmětu a 2800 znaků textu: celkem nejvýše 24 000 znaků obsahu.
Kontext je vždy označen jako neúplný. Druhý dotaz načte pouze explicitně přiřazený,
nesmazaný pobyt: termín, stav a počty dospělých, dětí, kojenců a nezařazených hostů.
Příprava konzistentního snímku používá stávající krátký zámek korespondence; síťové
volání už běží mimo transakci. Další kontroly konceptu a outboxu mají konstantní
počet dotazů nezávislý na počtu zpráv.

Adresy a jména z hlaviček, kontakty hosta, poznámky rezervace, fakturace, přílohy,
podpis a ruční text konceptu se samostatně nepředávají. Osobní údaje obsažené přímo
v povoleném textovém výřezu e-mailu či v záměru mohou být součástí API požadavku;
nejde o anonymizaci textu. Záměr má nejvýše 1000 znaků. Zapnutí funkce proto znamená
souhlas provozovatele s tímto rozsahem externího zpracování.

Model má e-maily chápat výhradně jako nedůvěryhodná data, hlásit rozporné termíny,
nepotvrzovat návrhy hosta jako fakta a neslibovat neověřenou dostupnost, cenu,
slevu či změnu pobytu. Vrací pouze tělo a upozornění; jiná pole, odmítnutí, neúplný,
příliš velký nebo neplatný výstup aplikace odmítne. **Strukturální validace není
záruka věcné správnosti modelu.** U každého náhledu je proto vždy upozornění na
neúplný kontext a nutnost ověřit termíny a sliby, i když model žádnou nejasnost
neuvede. Testy s Req.Test ověřují hranice požadavku a reakce aplikace, nikoli kvalitu
skutečného modelu nebo odolnost proti všem prompt injection útokům.

Náhled se bezpečně vykreslí jako text. **Převzít do konceptu** mění pouze tělo;
adresáty, předmět a podpis zachová. Poté lze text běžně upravit. Návrh je svázán
s ID a verzí konceptu; ruční změna v tomto či jiném okně, zahození konceptu nebo
zmrazení do outboxu převzetí zablokují. Zohlední se i poslední hodnoty formuláře
odeslané spolu s převzetím. Uložení používá původní optimistický zámek a kontrolu
oprávnění ke zdrojové zprávě. AI nikdy sama neodesílá ani nemění rezervaci, přiřazení,
přečtenost, stav práce nebo finanční záznamy. Odeslání je stále samostatné ruční
**Odeslat** přes existující neměnný outbox.

Návrh a záměr žijí pouze v otevřeném editoru; po zavření/reloadu se obnoví trvalý
ruční koncept, nikoli náhled AI. Výpadek, timeout, odmítnutí či neplatný výstup
koncept nepřepíšou a neblokují ruční odeslání. Při chybě lze pokračovat ručně nebo
spustit nový návrh. Vypnutí konfigurace zachová koncepty a celé SMTP workflow.
Etapa nevyžaduje migraci ani novou frontu; žádné skutečné API/SMTP volání není
součástí vývojových testů.

## Založení rezervace z pošty (ruční etapa 6a)

**Vytvořit rezervaci** u zprávy nebo otevřeného vlákna otevře původní rezervační
formulář s podklady. Termíny, počty hostů, stravování a poznámky doplňte a ověřte
ručně, případně využijte volitelné AI předvyplnění popsané níže.
Jméno a e-mail z hlavičky jsou pouze editovatelný kontakt. Přesná adresa nebo již
ručně propojený kontakt nabídnou možné existující hosty; volba je výslovná a shoda
domény nic nepropojuje. Po výběru hosta se zobrazí nejvýše deset jeho posledních
nesmazaných pobytů, abyste mohli ověřit, zda už rezervace existuje. Původní databázová
unikátnost hosta a data příjezdu i validace dostupnosti zůstávají aktivní.

Vyberte 1 až 200 zpráv, které se mají po potvrzení přiřadit nové rezervaci.
Výběr je po 20 zprávách na stránku a zůstává zachovaný při stránkování. Zprávy
již přiřazené jinam nebo označené jako irelevantní jsou blokované. Nejdříve je
výslovně vyřešte v poště a poté otevřete nový formulář. Žádné tiché přesuny,
automatické přiřazování nebo změny hranic vláken neprobíhají. Změnu přiřazení
během vyplňování zachytí opětovná kontrola při uložení a celou operaci odmítne.

Výřez každé zprávy má nejvýše 4000 znaků, plný text je dostupný pod odkazem
**Celá zdrojová zpráva** v nové kartě. Čtení těchto podkladů nemění nepřečtenost.
Zprávy se vykreslují jako escapovaný prostý text; přílohy zůstávají ve schránce.
Všechny nové obrazovky jsou uvnitř původní administrátorské PIN ochrany.

V tomto průchodu **Použít údaje hosta** pouze připraví údaje nového hosta;
nevytvoří jej v databázi. Zkontrolujte je a stiskněte **Uložit rezervaci**.
Host (pokud je nový), rezervace, vybrané vazby a trvalé podklady se uloží atomicky.
Využívá se původní vytváření rezervace včetně pokojů a výchozího interního účtu,
bez vystavení faktury, externího účetního volání či odeslání e-mailu.
Při validační chybě nebo konfliktu nevznikne ani opuštěný host. Již existující
primární e-mail nebo ručně propojená kontaktní adresa vytvoření dalšího hosta
zablokují a vyžádají výběr existujícího. Původní ostatní cesty vytváření hostů se
nemění.

Podpisovaný odkaz platí 30 dní a obsahuje unikátní ID požadavku. Dvojklik, retry
nebo reload téhož odkazu po úspěchu otevře původní rezervaci bez opakovaných zápisů.
Nejde o automatickou deduplikaci všech podobných e-mailů: nové otevření akce má
nové ID a před uložením je stále potřeba zkontrolovat existující pobyty.
Po uložení se otevře komunikace nové rezervace. **Podklady ze založení rezervace**
uchovají odkazy na vybrané zprávy i po pozdější ruční změně jejich přiřazení.

**Zpět do pošty** ruční formulář neuloží. Neuložený formulář není trvalý koncept;
reload před uložením vyžaduje nové vyplnění a výběr zdrojů. Data existujících hostů,
rezervací a vazeb tím nevznikají ani se nemění. Podpisovaný odkaz je provozní
identifikátor, nikoli náhrada PIN autentizace; neposílejte jej hostům.

Nasazení: aplikujte migraci `20261203050000_add_mail_booking_creations.exs` před
novou aplikací. Přidává tabulku původu a idempotence, žádné nové proměnné prostředí,
závislosti nebo fronty. Rollback tabulky zruší ochranu historických požadavků a
jejich dohledatelné podklady; rezervace, hosté a ručně potvrzená přiřazení zůstanou.
Staré odkazy proto při případném návratu verze nepoužívejte k novému ukládání.

Načítání je hromadné: jeden dotaz na stránku zdrojů a jejich přiřazení, omezený
dotaz na přesné kontakty a jeden na možné pobyty vybraného hosta. Uložení zamkne
vybrané zprávy a načte jejich aktuální stav hromadně, přiřazení zapíše jedním bulk
upsertem. Podklady v detailu pobytu jsou jeden dotaz. Žádné nové dotazy na řádky
seznamu pošty. Kvůli reprodukci a opravě chyby renderu formuláře byla spuštěna
cílená lokální sada: 54 testů prošlo, bez skutečných externích služeb. Projektový
formatter, kompilace bez varování a build assetů prošly na připnutém toolchainu.
Kompletní aplikační a browser sada se lokálně nespouštěla; aktuální CI ověří zadavatel.


## AI předvyplnění rezervace z pošty (etapa 6b)

Ve formuláři **Vytvořit rezervaci** klikněte na **Vyplnit z e-mailů**. Až osm
nejnovějších nepřiřazených zpráv je předvybraných; výběr lze změnit pod **E-maily**.
AI rovnou doplní běžný formulář. Vyplněná pole mají zvýraznění a značku **AI**;
po ruční změně hodnoty označení zmizí. Poznámka i stravování jsou viditelné ve
formuláři. Citace a podrobnosti jsou pod sbalenými **Podklady AI** a **K ověření**.
Není zde samostatný návrh ani krok přebírání hodnot. Po kontrole použijte
**Uložit rezervaci**.

Funkce sdílí existující konfiguraci poštovní AI: `MAILBOX_REPLY_AI_ENABLED`,
`OPENAI_API_KEY` a `MAILBOX_REPLY_AI_MODEL` (výchozí `gpt-5.4-mini`).
Nepřibývá proměnná, migrace, závislost ani fronta.

Do OpenAI Responses API se odešlou pouze vybrané zprávy: ID zdroje, směr, datum,
předmět do 200 znaků, prvních 4 000 znaků prostého textu a jméno/adresa
odesílatele a nejvýše 10 příjemců (každá kontaktní hodnota do 254 znaků).
Přílohy, HTML, databáze hostů, ostatní zprávy a rozpracovaný formulář se neposílají.
Požadavek používá `store: false`, strict JSON, nejvýše 4 000 výstupních tokenů,
timeout odpovědi 45 sekund (připojení 10 sekund), bez nástrojů a automatického
opakování. Nové vyvolání obsluhou znamená nový placený požadavek; denní rozpočet
aplikace nevynucuje. Výřezy jsou dostupné v rozbalitelném výběru e-mailů.

Návrh může obsahovat jméno, e-mail a telefon kontaktu, termín, počty hostů,
stravování, diety a poznámku. Každý údaj má odkaz na vybranou zprávu a přesnou
citaci, jejíž přítomnost v odeslaném podkladu ověřuje server. Kontroluje se typ,
povolené hodnoty, jedinečnost polí a u dat výslovný rok v citaci. Citace není
důkazem, že je údaj dohodnutý nebo správně interpretovaný: ověření dělá obsluha.
Pokyny modelu požadují vynechání chybějících údajů, označení rozporů a nejistoty,
žádné odhady roku, věku nebo počtů strávníků. Nepotvrzují dostupnost ani ceny.

Jisté hodnoty se vloží přímo do formuláře. Nejisté nebo rozporné údaje se
nepřebírají; příslušná pole vybízejí k ručnímu doplnění. Server stále ověřuje
citace, povolená pole a hodnoty, výslovný rok a zdrojové zprávy.

Po úspěšném vytěžení aplikace automaticky vybere hosta podle přesného e-mailu
nebo ručně propojené kontaktní adresy. Existujícímu hostovi nemění údaje.
Když shoda neexistuje, **nového hosta ihned vytvoří a vybere**. Při chybějícím
kontaktu v extrakci lze použít jedinou jednoznačnou protistranu z hlaviček;
pokud nemá jméno, použije se jako jméno jeho e-mail. Doména sama hosta neurčuje.
Nejasný kontakt nebo více shod vyžaduje ruční volbu hosta. Již ručně vybraný
host zůstává zachovaný. Opakované i souběžné výsledky používají stejného hosta.

Výsledek se před zápisem hosta a vyplněním porovná se snímkem formuláře,
hosta/pokojů a výběru zdrojů. Pokud obsluha během generování něco změnila,
ruční údaje zůstanou a vyplnění lze spustit znovu. Zprávy a jejich přiřazení se
znovu ověří hromadně pod původním zámkem pošty; změněný, smazaný, přesunutý či
irelevantní zdroj vyplnění zablokuje ještě před vytvořením hosta. Předvýběr i
ověření zpráv jsou hromadné, bez N+1. Neplatný výstup, odmítnutí či výpadek
nepřepisuje formulář ani nevytváří hosta.

**Uložit rezervaci** zachovává původní transakční přiřazení zpráv, kontroly
pokojů a idempotenci. Rezervace ani přiřazení nevzniknou během AI vyplnění.
Automaticky založený host však již existuje a při zrušení formuláře nebo
validační chybě rezervace zůstává uložený. Ruční cesta bez AI nadále odkládá
založení hosta až na uložení rezervace. Fakturace ani odesílání e-mailů se nemění.

Testy přes `Req.Test` a LiveView pokrývají přímé vyplnění a označení polí,
automatického hosta, opakování a souběh, nejisté údaje, změny formuláře a zdrojů,
výpadky i ruční dokončení rezervace. Spuštění celé sady zůstává v CI.

## Odesílání bez dialogu a výslovné mazání zpráv (04.12. 2026)

**Odeslat** nyní odešle jediným kliknutím přes původní neměnný outbox. Totéž platí
pro **Zkusit znovu** u jednoznačně neodeslaného pokusu. Zůstávají ochrany proti
dvojkliku, souběhu a automatickému opakování nejasného SMTP výsledku. Potvrzení
ručního rozhodnutí o nejasném výsledku se nemění: není to běžné odeslání.

Prázdný, pouze mezerový nebo jen prefixový předmět (např. samotné `Re:`) má vlastní upozornění už v editoru a server
vrátí **Doplňte předmět e-mailu** bez vytvoření outboxu. Koncept přitom může být
neúplný a lze jej uložit. Při chybě odeslání se uchovají i poslední hodnoty právě
odeslaného formuláře, nejen dříve automaticky uložená verze.

U jednotlivé zprávy je **Smazat** s potvrzením nevratného odstranění. Maže jednu
logickou zprávu a její známé kopie, nikoli celé vlákno. V poště je také stránkovaný
přehled **Dříve označené irelevantní zprávy**, odkud lze jednotlivě odstranit dříve
skrytý spam. Neprobíhá automatické rozpoznávání ani hromadné mazání spamu.

Po potvrzení se v jedné transakci trvale odstraní obsah, hlavičky, výskyty, ruční
přiřazení a případný neodeslaný koncept odpovědi. Prázdné vlákno se odstraní;
ostatní zprávy, jejich stav a rezervace zůstávají beze změny. Historie založení
rezervace si ponechá technické ID zdroje, ale smazaný obsah už z ní nelze otevřít.
Dokončený záznam SMTP outboxu už smazání zdroje ani odeslané zprávy neblokuje.
Historie odeslání se archivuje odděleně: její původní příjemci, předmět, tělo,
MIME, identita a výsledek zůstávají neměnné. Smazání zprávy z pošty tedy není
výmazem tohoto auditního obsahu. Živé vazby se odpojí a původní ID zůstanou v
`deleted_source_message_id` / `deleted_sent_message_id`. Blokované zůstávají
pokusy queued/sending/unknown a u samotné odeslané zprávy aktivní nebo nejisté
ukládání kopie; nejdřív je potřeba dokončit nebo ověřit jejich výsledek.

Zůstává jen obsahově prázdný technický záznam: UUID, SHA-256 otisk, známý účet,
složka, UIDVALIDITY/UID a stav smazání. Neobsahuje předmět, adresy protistran, text
ani MIME. Tento záznam zabraňuje opětovnému importu stejného obsahu po resetu
kurzoru, změně historie nebo UIDVALIDITY. Běžný import načítá otisky hromadně pro
dávku; nepřidává nový lookup pro každý řádek pošty. Nově nalezená přesná kopie
znovu nevytvoří místní zprávu, ale doplní technický cíl pro stejné výslovné smazání.
Stará UID z překonané UIDVALIDITY se nikdy nepoužijí k zápisu.

Oban fronta `mailbox_deletions` zpracuje smazání na serveru odděleně od SMTP,
APPEND a čtecího importu. Použije původní IMAP TLS/credentials, pouze pro odpovídající
účet a aktuálně povolené složky. Před zápisem ověří UIDVALIDITY, podporu UIDPLUS
(nebo IMAP4rev2), existenci konkrétního UID a přesný obsahový otisk přes omezený
BODY.PEEK. Potom provede pouze `UID STORE <uid> +FLAGS.SILENT (\Deleted)` a
`UID EXPUNGE <uid>` a ověří nepřítomnost. **Nikdy nevolá mailbox-wide EXPUNGE ani
CLOSE**, které by mohly odstranit i cizí zprávy označené ke smazání jiným klientem.
Nejde o přesun do Koše; obsah se na serveru odstraňuje trvale.

Chybějící UID je bezpečný dokončený výsledek. Timeout po možném smazání dovoluje
opakování jen po novém ověření identity; nevede k práci s pořadovým číslem nebo
jinou zprávou. Změna UIDVALIDITY vyžádá synchronizaci, která může dohledat novou
identitu přesného obsahu. Server bez bezpečné podpory UID mazání zůstane beze
zápisu a zobrazí se omezení. Nehledají se neimportované složky ani jiné účty.

V panelu pošty je jedním omezeným souhrnným dotazem vidět počet nedokončených
smazání a nejvýše deset posledních stavů, bez původního obsahu. Worker má pět
automatických pokusů a bezpečné ruční **Zkusit smazání znovu**; může ověřovat i po
přerušení procesu. Dokud smazání na serveru není potvrzené, UI jej nevydává za
hotové. Místní obsah zůstane smazaný i při výpadku, jiné konfiguraci nebo plné
nedostupnosti IMAP. Stav po přerušeném workeru může zůstat čekající a lze jej
ručně zopakovat. Synchronizace opačným směrem se nepřidává: vzdálené smazání samo
stále nikdy nemaže jinou místní zprávu.

Nasazení vyžaduje migraci `20261204010000_add_mail_deletions.exs` a spuštěnou frontu
`mailbox_deletions` (je zahrnuta v konfiguraci). Bez nových secrets či závislostí.
Rollback neobnoví smazaná data; odstraněním tabulky zanikne ochrana před reimportem
a stav zbývajících serverových cílů. Databázový ani serverový obsah se z tohoto
technického záznamu nedá obnovit. Ostré schopnosti a oprávnění serveru ověřte po
nasazení na jedné nepotřebné zprávě. Vývojové testy používají pouze falešný IMAP
transport a adaptér, nikdy ostrou schránku.

Ověření této změny: 112 cílených testů prošlo včetně ochrany outboxu, reimportu,
ztraceného potvrzení, prázdného předmětu a zachování rezervací. Formatter,
kompilace bez varování a build assetů prošly na připnutém toolchainu. Kompletní
aplikační a browser sady ani ostrá schránka se nepoužily; výsledky CI ověří zadavatel.
Pravidla cíleného odstranění vycházejí z [RFC 4315 §2.1](https://www.rfc-editor.org/rfc/rfc4315.html#section-2.1).


### Mazání zpráv s dokončenou historií odeslání (oprava po #187)

Po přijetí SMTP nebo jednoznačném neodeslání lze zprávu smazat stejnou akcí jako
ostatní poštu. Zachová se pouze samostatná historie pokusu v outboxu, nikoli živá
zpráva. Zdroj odpovědi a odeslanou zprávu lze odstranit nezávisle. Ostatní zprávy,
rezervace, interní účty a vydané dokumenty se tím nemění. Oprava navazuje na již
sloučené #187; sloučené PR nelze dodatečně rozšířit novým commitem.

V jedné transakci se zamknou související pokusy, ověří jejich stav a hromadně
zaznamenají původní ID. Foreign keys pak živé odkazy při odstranění nastaví na NULL.
Odpověď se smazaným zdrojem se nesmí začít chovat jako samostatný koncept v globální
poště. Starý klient nemůže vyvolat nové SMTP retry smazané zprávy; pro vědomé nové
odeslání se použije nový e-mail. Přijetí poskytovatelem zůstává historickou
informací, nikoli tvrzením, že zpráva stále leží ve schránce.

Smazání samotné odeslané zprávy zruší její dosud nezačaté ukládání kopie a posune
číslo pokusu. Claim, prepare-append, finish i reconciler smazanou zprávu ignorují,
aby ji starý worker nevrátil přes APPEND ani do místní pošty. V historii se zobrazí
**Zpráva smazána z pošty**, bez nabídky znovu uložit kopii. Smazání pouze příchozího
zdroje nijak neruší uložení jiné, dosud zachované odeslané odpovědi.

Je-li známé APPENDUID, přidá se jako cíl smazání i před běžným importem. Pokud je
potvrzená/serverová kopie známá, ale její UID zatím ne, zůstane smazání nedokončené
a zařadí se synchronizace dané složky. Přesná kopie se podle technického otisku
potlačí, její nové UID se připojí k mazání a nahradí čekání na dohledání. Zpráva se
neobnoví a žádné UID se neodhaduje. Tato cesta může čekat na dostupné připojení,
povolený rozsah importu nebo ruční spuštění synchronizace.

Před novou aplikací je nutná migrace
`20261204020000_allow_deleting_mail_with_delivery_history.exs`. Přidává historická
ID a mění dvě živé FK vazby na ON DELETE SET NULL; zmrazený obsah zůstává beze změny.
Rollback funguje před použitím nového mazání. Jakmile existují historická ID
smazaných zpráv, migrace odmítne krok down, aby neztratila jejich původ a nevrátila
staré chování, které by mohlo zprávu znovu vytvořit. Historii kvůli rollbacku nemažte.
Bez nových secrets, závislostí nebo front.

Regrese pro opravu nahlášeného blokování: **79 cílených testů prošlo** (seed `408877`),
včetně UI odstranění zdroje i odpovědi, zachování neměnného snapshotu, aktivních a
nejasných pokusů, zrušení starých copy workerů, APPENDUID a kopie dohledané importem.
Pouze falešné adaptéry; žádné ostré SMTP/IMAP volání. Kompletní sady a CI ověří
zadavatel; na CI se nečeká a stav se nepolluje.

### Formátovaný editor a společný podpis

Při odpovídání se seznam vláken a historie dočasně skryjí. Na široké obrazovce
je vlevo konkrétní zdrojová zpráva s přílohami a vpravo koncept odpovědi;
obě části se posouvají nezávisle. Na úzké obrazovce zůstává zdroj v samostatné
posuvné části nad konceptem. Kurzor přejde rovnou do těla odpovědi. Zavření
konceptu vrátí původní pozici ve vlákně a fokus na tlačítko odpovědi.
Stejné zobrazení používá globální pošta i komunikace rezervace. Zdroj se načítá
jen pro vybranou zprávu a ve stejném přístupovém rozsahu jako koncept;
průběžné ukládání znovu nenačítá její tělo ani přílohy.

Nový email i odpověď v globální poště a u rezervace používají jednoduchý vizuální
editor: **tučné písmo**, *kurzívu*, odrážky, odkazy (`https`, `http`, `mailto`),
odstranění formátování, odstavce, zalomení řádků a zpět/znovu. Fungují také
Ctrl/Cmd+B a Ctrl/Cmd+I. Vložený obsah si ponechá podporované formátování;
barvy, fonty, obrázky, tabulky a aktivní HTML se nepřenášejí. Rozbalovací
**Náhled zprávy** ukazuje serverem očištěný obsah po uložení.

V záhlaví globální pošty otevřete **Společný podpis**. Je dostupný se stejným
admin PINem i bez SMTP. Podpis se uloží až tlačítkem **Uložit podpis**; prázdný
podpis je platný. Jeden podpis platí pro celou instalaci a přežije restart.
Nové koncepty dostanou jeho kopii. Starší koncepty, fronta a historie se změnou
nastavení nepřepisují. Podpis v konkrétním emailu lze samostatně upravit nebo
vyprázdnit; **Použít společný podpis** po potvrzení nahradí jen tento podpis.
Při konfliktu dvou oken zůstane místní obsah dostupný ke zkopírování a uložení
se zablokuje do opětovného otevření. Nastavení podpisu nabízí znovunačtení.

Automatické ukládání a obnova formuláře zahrnují HTML obou editorů.
**Uloženo** označuje potvrzení serveru; běžné potvrzení nenahrazuje DOM editoru,
kurzor ani historii zpět/znovu. Šablony a převzetí AI bezpečně převedou svůj
prostý text a nahradí pouze tělo. Odeslání i explicitní nahrazení zahrnují aktuální
formulář, takže nečekají na doběhnutí předchozího automatického uložení.
Neznámé `{{proměnné}}` v těle, podpisu nebo předmětu blokují odeslání.

Server používá HtmlSanitizeEx 1.5.6 (MIT, parser mochiweb) s vlastní striktní
politikou. Povoluje pouze `p`, `br`, `strong`, `em`, `ul`, `li`, `a` a bezpečné
`href`; varianty `b`/`i` normalizuje. Text odvozuje ze stejného očištěného HTML,
včetně odrážek a cílů odkazů. Limity zůstávají 100 000 znaků těla a 4 000 podpisu;
před parsováním se navíc kontroluje 400 000 / 32 000 bytů HTML, poté hloubka
64 a nejvýše 20 000 uzlů na pole. Prázdné formátování není platným tělem zprávy.

Fronta zmrazí text, HTML a celé `multipart/alternative` MIME (nejprve UTF-8
`text/plain`, potom `text/html`). SMTP, retry a IMAP APPEND nadále používají
přesně stejné MIME: textové zprávy z uloženého `raw`, zprávy s přílohami z ověřeného neměnného snapshotu. HTML historie a čtečky pochází jen z tohoto snapshotu,
lokálně nebo při importu ověřeném zároveň Message-ID a obsahovým otiskem.
Samotná shoda textu ani Message-ID nestačí. Importní algoritmus otisků se nemění.
Příchozí a externě odeslané zprávy se dál zobrazují jako escapovaný prostý text.
Seznamy nenačítají HTML ani podpis po jednotlivých řádcích.

Pro čtení se při importu navíc ukládá `display_text`: prostý text odvozený z HTML
varianty zprávy, pokud je dostupná a čitelná. Zachovává odstavce, zalomení,
podpisové řádky, citace, odrážky, oddělení buněk tabulek a cíle bezpečných odkazů.
Skripty, styly, komentáře ani vzdálené obrázky se nespouštějí a nestahují.
Prázdné, neplatné nebo příliš složité HTML použije původní textovou variantu.
Původní `text_body`, MIME otisk, odeslané snapshoty a obsah konceptů se nemění.

Migrace `20261216120000_add_mail_reading_text.exs` přidává nullable textový sloupec
bez hromadného stahování historie. U starších zpráv se doplní při otevření těla
nebo odpovědi společně s existujícím načtením příloh, přes read-only IMAP
`BODY.PEEK`, po ověření UIDVALIDITY a obsahového otisku. Po úspěchu se varianta
uloží a znovu nestahuje; při výpadku zůstane dostupný původní text a další
otevření může načtení zopakovat. Zprávy bez dostupné serverové kopie zůstanou
u dosavadního textu. Zobrazení nemění příznak přečtení na IMAP serveru.

Stejnou čitelnou variantu používá zdroj odpovědi, otevřené tělo i náhledy zpráv
a vláken. Náhledy sjednotí bílé znaky před zkrácením; náhled vlákna má nejvýše
dva řádky, sbalená zpráva tři. Dotazy nadále vracejí omezené náhledy jedním
dotazem na stránku. Staré náhledy se vylepší po prvním úspěšném otevření zprávy;
seznam sám nevyvolává IMAP stahování jednotlivých zpráv.

Textové náhledy v seznamu vláken a u sbalených zpráv obsahují pouze aktuální
část zprávy. Společný převod před sjednocením bílých znaků odstraňuje řádky
citované značkou `>`, běžné oddělovače původní/přeposlané zprávy, úvodní řádky
typu „Dne … napsal:“ / „On … wrote:“ a bloky poštovních hlaviček včetně
odesílatele a data citované zprávy. Odpovědi pod nebo mezi označenými citacemi
zůstávají viditelné. Pokud zpráva obsahuje pouze citaci, náhled je prázdný;
nenahrazuje se starší zprávou z vlákna.

Rozpoznávání je konzervativní: samotné datum nebo izolované „Od:“ nestačí
k odříznutí textu. Nestandardní neoznačenou historii nelze vždy spolehlivě
odlišit od nové odpovědi. Otevřená zpráva i zdroj vedle konceptu zachovávají
celou historii v rozbalitelných citacích. Náhled používá nejvýše prvních 2000
znaků dostupného textu
z existujícího dotazu, bez dalších dotazů nebo IMAP přístupů. Úprava náhledů
platí i pro již uloženou poštu; nevyžaduje novou migraci ani konfiguraci.

V detailu zprávy, samostatném zdroji i vedle konceptu odpovědi jsou rozpoznané
citace ve výchozím stavu sbalené. Tlačítko se třemi tečkami rozbalí či sbalí
citaci přímo na jejím místě v textu; funguje také klávesnicí. Odpovědi vložené
mezi citace zůstávají viditelné a zachovává se jejich pořadí. Obsah tvořený jen
citací nabízí stejné tlačítko. Volba rozbalení přežije pravidelný LiveView patch
pomocí stávajícího hooku `ReservationDisclosure`.

Detail používá společné rozpoznávání citací s náhledy, ale zpracuje celý již
načtený obsah bez limitu 2000 znaků náhledu. Nic neodstraňuje z uložené zprávy
ani z příloh a nevyvolává další dotazy či IMAP přístupy. Podporované HTML
formátování se zachovává po serverové sanitizaci; oddělené části mají vyvážené
značky a bezpečné odkazy. U mimořádně členitých HTML odpovědí se použije plný
sanitizovaný text, aby bylo zpracování omezené a všechny odpovědi i citace
zůstaly dostupné. Čtecí text má velikost 14 px a řádkování 1,6; písmo editoru
odpovědi se nemění. Tato změna nevyžaduje migraci ani novou konfiguraci.

Nasazení vyžaduje migraci `20261204030000_add_correspondence_rich_text.exs` před
novou aplikací. Přidává jediný globální řádek `correspondence_settings` s prázdným
podpisem a nullable HTML sloupce konceptů, fronty a zpráv. Staré texty se hromadně
nepřepisují. Nejsou potřeba nové proměnné prostředí, služba ani fronta. Tiptap
3.35.1 (MIT) a jeho omezená rozšíření jsou uzamčené v `assets/package-lock.json`.
Build potřebuje Node.js/npm: `mix assets.setup` provede `npm ci`; Docker instaluje
Node.js pouze v builderu. Uvítací, předpříjezdové, hromadné a fakturační emaily
se touto změnou neupravují.

Při návratu ke staršímu kódu ponechte poštu jen ke čtení a zavřete editory:
starý kód nesmí upravovat nové formátované koncepty, aby neoddělil text od HTML.
Datové sloupce nemažte; textové odvozeniny a zmrazené MIME zůstávají použitelné.

Regresní pokrytí je doplněno o sanitizaci, limity, podpisy a jejich konflikty,
MIME, neměnné retry/APPEND, přesné párování kopií, šablony a AI. CI navíc spouští
WebKit scénář skutečného editoru, ukládání, dvou oken, mobilní šířky a reconnectu.
Při následné opravě CI prošlo lokálně 75 cílených Elixir/LiveView testů a celý
automatický browser scénář editoru v Chromiu. WebKit a zbývající sady ověří
zadavatel v GitHub CI. Formatter, kompilace a build assetů byly ověřeny na
připnutém toolchainu. Ostré SMTP/IMAP se nepoužilo.

Při reconnectu klient předá pouze identitu otevřeného editoru a scope. Server
před automatickou obnovou formuláře vykreslí stejné pole těla a podpisu, takže
se obnoví i dosud neuložené offline úpravy. Identita není zdrojem oprávnění:
UUID a scope se kontrolují a koncept znovu ověřuje dostupnost zdroje. Při změně
konceptu v jiném okně dál platí kontrola verze a zákaz odeslání při konfliktu.
Obsah zprávy se neukládá do URL ani browser storage.


## Přílohy a dočasné odchozí úložiště (04.12. 2026)

Příchozí zprávy i importované odeslané zprávy mají v otevřené čtečce seznam příloh
s názvy a velikostmi. **Stáhnout** stáhne soubor, nikdy neotevírá náhled. Inline
obrázky a přiložené `.eml` se nabízejí stejně. Endpoint je pouze za admin PINem,
kontroluje scope zprávy/konceptu a vrací `attachment`, `application/octet-stream`,
`no-store`, `nosniff` a bezpečný název. Obsah HTML/SVG ani vzdálené odkazy nenačítá.

Databáze uchovává jen metadata (včetně velikosti, SHA-256 a MIME cesty konkrétního
výskytu). Obsah příloh není v `raw`, JSON, jobs ani trvalé lokální cache. Původní
textová a HTML těla zpráv/konceptů zůstávají v DB. Import krátce používá omezenou
RAM pro původní přesný kanonický fingerprint; různé přílohy se stejným Message-ID
se neslučují. Samotné Message-ID není ověření downloadu ani odeslané kopie.

Limity: **15 000 000 dekódovaných bajtů celkem**, nejvýše 20 souborů, raw MIME
23 000 000 B, text 500 000 B, MIME nejvýše 100 částí a 12 úrovní. Import načítá
jednu zprávu v dávce. Jiné přílohy nelze kvůli limitu potichu vynechat; odmítne se
celá zpráva/příprava. Server poskytovatele může mít nižší limit. Paměťový a časový
profil je potřeba ověřit v izolovaném pilotu; parser má současně v RAM raw a
pracovní dekódované reprezentace.

Staré zprávy dostanou manifest při výslovném otevření (nikoli pro každý řádek
seznamu). Před uložením se ověřuje původní fingerprint. Změna UIDVALIDITY ani
změna účtu/endpointu neumožňuje použít původní UID. Pokud zdroj zmizí, download
zkusí jiný už evidovaný ověřený výskyt; jinak oznámí nedostupnost. Smazání na
mailserveru tedy může způsobit ztrátu přílohy. Funkce není archiv.

Staré chyby `message_too_large` lze v release konzoli znovu zařadit:

```elixir
{:ok, page} = CozyCheckout.Correspondence.Sync.enqueue_large_message_backfill()
# Pokud page.next_after_id není nil, pokračovat dalším explicitním během:
CozyCheckout.Correspondence.Sync.enqueue_large_message_backfill(page.next_after_id)
```

Jde o keyset dávky nejvýše 100 výskytů; každý job zpracuje jednu zprávu. Pevné
počáteční datum, potlačení smazaných zpráv a skryté/odmítnuté chyby zůstávají
zachované. Pro jednotlivou chybu nadále funguje **Zkusit znovu**.

### Ukládání odchozích příloh

Nové uploady a připravené odchozí zprávy výchozím nastavením používají soukromé
**dočasné lokální úložiště** aplikace. Upload proto nečeká na zápis a ověření
spravované IMAP složky. Příchozí přílohy, import a kopie do Odeslané pošty dál
používají IMAP. Textová/HTML těla i historie zůstávají v DB, obsah příloh nikdy.

| Proměnná | Význam |
| --- | --- |
| `MAILBOX_ATTACHMENTS_ENABLED` | `true` povolí nové uploady; výchozí `false` |
| `MAILBOX_ATTACHMENTS_STORAGE` | `local` (výchozí), nebo původní volitelný režim `imap` |
| `MAILBOX_ATTACHMENTS_SPOOL_DIR` | Absolutní soukromý adresář; Docker nastavuje `/app/var/mail-spool`, jinak podadresář v systémovém temp |
| `MAILBOX_ATTACHMENTS_FOLDER` | Potřebná pouze pro nové uploady v režimu `imap` a přístup ke starým IMAP objektům |

Před nasazením aplikovat migraci `20261204200000_add_local_mail_spool.exs`.
Existující objektové řádky zůstávají IMAP zdroji; nová metadata určují typ úložiště.
Není přenos obsahu do DB ani automatické přepisování starých zpráv.

V Coolify připojit **persistentní volume na `/app/var/mail-spool`**, zapisovatelný
pro uživatele `nobody` v kontejneru. Adresář musí být mimo veřejně servírované
soubory. Lokální režim se zapne automaticky, není nutné přesouvat ani přejmenovávat
IMAP složku `prilohy`. Všechny instance aplikace a workery musí používat stejný
volume se stejnou absolutní cestou. Při změně cesty/účtu nejprve vyřešit frontu;
stará reference se nesmí přesměrovat na jiný zdroj.

Bez připojeného volume jde stále o dočasné soubory uvnitř kontejneru: přežijí
restart procesu, ale výměna kontejneru, ruční mazání temp nebo výpadek disku je
může ztratit. Chybějící soubor zablokuje odeslání před SMTP claimem; zpráva se
nikdy neodešle bez chybějící přílohy. Ztracený koncept je potřeba opravit novým
uploadem. Spool není archiv; sledujte volné místo na disku.

Editor soubory automaticky nahraje. **Přílohy uloženy ke konceptu** znamená
ověřený zápis a připojení k aktuální verzi konceptu. Pracovní upload soubor
LiveView se po spotřebování odstraní, vlastní spool zůstává do dokončení práce.
Na disku jsou pouze generované UUID názvy, adresář má práva 0700 a soubory 0600.
Zápis probíhá mimo DB transakci přes exkluzivní pracovní soubor, sync, atomickou
publikaci a kontrolu SHA-256. Reload/restart obnoví DB odkazy; souběžnou editaci
chrání verze konceptu. Po dobu uploadu nelze odeslat neúplnou sadu.

### Neměnný outbox, Sent kopie a zotavení

Při **Odeslat** se před DB transakcí načtou a ověří přílohy a uloží přesné neměnné
MIME do stejného dočasného úložiště. Krátká transakce poté znovu ověří koncept
včetně verze a vytvoří jeden outbox/job. Outbox s přílohami má raw = NULL a pouze
metadata/odkaz; textová starší raw cesta zůstává podporovaná. Místní přípravy mají
vlastní stabilní identitu a datum, takže je neblokují staré nejasné IMAP rezervace.

Worker načte a ověří neměnné MIME před trvalým SMTP claimem. Výpadek zdroje
neznamená nejasný výsledek SMTP: ponechá queued a zobrazí chybu. Po claimu zůstává
stávající ochrana proti dvojímu odeslání a stav unknown při přerušení. SMTP i Sent
kopie používají stejné bajty; nikdy je znovu neskládají ze změněného konceptu.
Selhání Sent kopie nespustí druhé SMTP a zatím uchová lokální zdroj pro opravu.

Dočasná data se po potvrzeném SMTP **nesmažou před ověřením Sent kopie**.
Po jejím importu se download metadata převážou na ověřený IMAP výskyt. Následující
minutový úklid odstraní místní snapshot i soubory zmrazeného konceptu. Od té chvíle
je trvalý obsah příloh jen v Odeslané poště. Živé koncepty neexpirují; queued,
sending, unknown, failed a neověřené kopie data chrání bez časového limitu.
Odebrané soubory, zahozené koncepty a nepotřebné rezervace mají ochrannou lhůtu
7 dnů. Úklid znovu kontroluje reference pod krátkým zámkem, nesleduje symlinky
a nemaže rekurzivně adresáře. Publikované soubory po pádu před DB potvrzením
lze znovu ověřit; nedokončené pracovní soubory se uklízejí po ochranné lhůtě.

### Starší spravované IMAP objekty

Původní IMAP reference dál používají původní účet, složku, UIDVALIDITY a hash.
Lokální režim je nemaže ani neprohledává jiné složky. Pokud zůstal neověřený
upload, nový soubor nahrajte znovu; nejistý APPEND se automaticky neopakuje.
Volitelný `MAILBOX_ATTACHMENTS_STORAGE=imap` vyžaduje oddělenou explicitní složku,
UIDPLUS/IMAP4rev2 a read-write SELECT. Původní cílený IMAP úklid zůstává zachovaný.

Chyby jsou konkrétní: nedostupný spool, limit, chyba spojení, práva složky,
UIDPLUS, odmítnutý APPEND nebo neověřený zápis. Logy obsahují pouze bezpečné
kategorie, bez hesel, názvů souborů, MIME nebo textů výjimek. Změna řeší primární
lokální cestu; nepředstírá ověření chování konkrétního produkčního IMAP serveru.

Rollback na raw-only či IMAP-only aplikaci není bezpečný s novými lokálními
objekty. Vypnout nové uploady, vyřešit pending/unknown a ověřit Sent kopie,
ponechat spool i objektová metadata. Obsah se kvůli rollbacku do DB nepřevádí.
