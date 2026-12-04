# Přílohy pošty: IMAP a dočasné lokální úložiště

- Stav: implementováno ve větvi; CI a izolovaný provozní pilot čekají na ověření
- Vytvořeno: 2026-12-04
- Aktualizováno: 2026-12-04
- Podklad: main `61c671831e695552ef825e02ffd559b117c55b06`
- Dokumentace: [MAILBOX_SYNC.md](../integrations/MAILBOX_SYNC.md)

## Cíl a potvrzený rozsah

Obsluha stáhne přílohu příchozí i importované odeslané zprávy a přiloží soubor
k nové zprávě či odpovědi. Stažení funguje v globální poště i u rezervace.
Náhled PDF/obrázků není součástí. Důležité soubory si obsluha archivuje ručně.

Aktualizované rozhodnutí uživatele: příchozí a archivní obsah příloh zůstává na
IMAPu, ale nové uploady, koncepty a neměnné odchozí MIME smějí dočasně používat
soukromý diskový spool aplikace. Odeslání již nemusí začínat zápisem do spravované
IMAP složky. Tato změna nahrazuje původní omezení „výhradně IMAP“ pro odchozí práci.

Obsah příloh se dál nikdy nezapisuje do DB: ani jako binary/base64, raw MIME,
JSON, Oban argumenty nebo diagnostika. DB smí obsahovat metadata a kontrolní
hashe. Textová/HTML těla zůstávají uložená současným způsobem. Spool není archiv;
po potvrzeném odeslání a ověřené Sent kopii se soubory odstraní. Nevyřešené pokusy
a živé koncepty data zachovávají. Aktuální implementace a nasazení jsou na konci
plánu; následující původní návrh dokumentuje předchozí etapy.

## Rozhodnutí uživatele

| Datum | Rozhodnutí | Zdroj |
| --- | --- | --- |
| 04.12. 2026 | Příjem i odesílání příloh | Odpověď v tomto zadání |
| 04.12. 2026 | Pouze stažení, bez náhledů | Odpověď v tomto zadání |
| 04.12. 2026 | Metadata v DB povolena, obsah příloh nikdy | Zadání a odpověď |
| 04.12. 2026 | Samostatná IMAP složka spravovaná aplikací včetně úklidu vlastních opuštěných konceptů | Odpověď |
| 04.12. 2026 | Součet příloh jedné zprávy nejvýše 15 MB před MIME zakódováním | Odpověď |
| 04.12. 2026 | Odchozí přílohy smějí dočasně používat úložiště Cozy Checkout a po odeslání se uklidí; prvotní IMAP zápis není nutný | Nové výslovné zadání po provozních chybách ověření |

Pro implementaci znamená 15 MB přesně 15 000 000 dekódovaných bajtů.
Limit platí i na jeden soubor; celkový limit se kontroluje serverem při uploadu
i při potvrzení odeslání. Rozumný počáteční limit je nejvýše 20 příloh.
Počet, retenční lhůty a technické limity níže jsou návrhy realizace, nikoli další
uživatelem výslovně zvolené požadavky.

## Výchozí stav před původní implementací (historie)

- `correspondence/imap.ex`: ověřené TLS, EXAMINE, UIDVALIDITY, omezené BODY.PEEK[],
  APPEND do Odeslané pošty a cílené mazání s ověřením identity a UID EXPUNGE.
  Není obecné BODYSTRUCTURE ani načtení konkrétní MIME části.
- `mime.ex`: přílohy již dekóduje pro obsahový fingerprint, ale ukládá jen
  `has_attachments`. Fingerprint zahrnuje obsah i strukturu, nelze jej nahradit
  pouhou shodou Message-ID.
- `occurrence.ex`: výskyt zprávy má mailbox, UIDVALIDITY a UID.
  MIME part locator musí patřit ke konkrétnímu zdrojovému výskytu, ne slepě ke
  všem kopiím logické zprávy.
- `sync.ex`: import ukládá metadata/text; dnešní limit celé zprávy je 2 MB.
  Pouhé přidání tlačítka ke stávajícím zprávám nevyřeší větší přílohy.
- `reply_content.ex`, `outbox.ex`, `outgoing.ex`: přesná odchozí MIME verze
  je nyní uložena v DB jako `raw`. SMTP i ukládání kopie ji čtou.
  Tuto cestu je nutné změnit před zapnutím odesílání příloh.
- `sent_copies.ex`: ověřování kopie a materializace pracují s celým MIME.
  Limity 2 MB jsou také ve vyhledávání kopií, APPEND a ověřování před mazáním.
- Existují izolované testy IMAP transportu, MIME, synchronizace, outboxu,
  sent copies a LiveView. Nepoužívat produkční schránku v automatických testech.

## Návrh dat a oprávnění

Migrace přidá metadata příloh (UUID, message/occurrence nebo draft/outbox vazba,
bezpečný zobrazovaný název, deklarovaný MIME typ, dekódovaná velikost, MIME part
locator, transfer encoding, hash a stav dostupnosti podle potřeby).
Zaznamenat stav načtení manifestu, aby „dosud neznáme“ nebylo zaměněno za „bez příloh“.

Spravovaný IMAP objekt bude mít stabilní interní identifikátor, roli
(draft soubor / zmrazená odchozí zpráva), účet, explicitní složku, UIDVALIDITY,
UID, verzi a ověřenou identitu/hash. V DB žádný obsah objektu.

Admin PIN chrání seznam, upload, download i všechny změny. Server ověří oprávnění
k dané zprávě/rezervaci stejně jako při čtení těla. Klient neposílá libovolný UID,
složku či MIME cestu: posílá pouze místní ID a server vybere ověřený zdroj.
Změna účtu nebo konfigurace nesmí nasměrovat starý objekt na jinou schránku.

## Příchozí zprávy a stažení

1. Běžný import získá manifest MIME příloh a uloží pouze metadata.
   Zachovat dosavadní kanonickou identitu zprávy a její deduplikaci.
2. První verze může zachovat úplné načtení zprávy do omezené pracovní paměti
   pro stávající přesný fingerprint; obsah příloh se po zpracování zahodí.
   Není to trvalé uložení. Nezavádět částečný fingerprint, který by sloučil různé
   zprávy se stejnými hlavičkami.
3. Pro větší zprávy zavést samostatně omezený přenos a dávkování: návrh limitu
   raw MIME 23 000 000 bajtů, součet dekódovaných příloh 15 000 000 bajtů,
   bounded text a počet/hloubka MIME částí. Velké zprávy zpracovávat jednotlivě;
   nezvyšovat původní dávku na 20 × 23 MB v paměti/transakci. Ověřit paměťové
   špičky parseru a timeouty. Serverový limit může být menší.
4. Download přes ověřené TLS zkontroluje účet, složku, aktuální UIDVALIDITY,
   existenci UID a identitu zprávy/části. Použije BODY.PEEK[part], bez změny
   přečtenosti. Dekóduje base64/quoted-printable a vrátí původní bajty.
   Chybná velikost, identita či kódování znamenají chybu, ne neověřený soubor.
5. Odpověď bude vždy attachment s bezpečným Content-Disposition, no-store,
   nosniff a bezpečným fallback názvem. HTML/SVG ani jiný obsah nevykreslovat.
   Nestahovat odkazy nebo vzdálené obrázky z mailu.
6. Pokud původní zdroj chybí, lze zkusit jiný již evidovaný ověřený výskyt.
   Změna UIDVALIDITY nikdy neopravňuje použít původní UID v nové generaci.
   Bez ověřeného zdroje zobrazit „Příloha již není na mailserveru dostupná“.
   Neprohledávat libovolné nesledované složky.
7. Inline obrázky v této etapě zobrazit jako soubory ke stažení; nepřidávat náhledy.
   Vnořenou message/rfc822 nabídnout jako soubor, zabránit duplicitnímu výpisu
   jejích vnitřních částí. Ošetřit RFC filename/name parametry a chybějící názvy.

Přesné ověření proti dosavadnímu fingerprintu může při prvním použití staré
zprávy vyžadovat bounded přečtení celého zdroje. Následující download již použije
ověřený manifest/hash části. Pouhý Message-ID není bezpečná náhrada.

## Starší zprávy

Manifest doplnit na vyžádání při otevření zprávy nebo explicitní akci, nikoli
síťovým dotazem pro každý řádek seznamu. Staré chyby message_too_large znovu
zpracovat řízenou úlohou s novými limity; neměnit původní pevné datum importu.
Backfill musí být obnovitelný, idempotentní a respektovat již smazané/odmítnuté
zprávy a existující potlačení zmazaných kopií.

## Koncepty a odesílání

### Uložení přiložených souborů

Vyhrazená explicitně nakonfigurovaná IMAP složka bude odlišná od Inbox/Sent.
Aplikace ji nebude běžně importovat. Při aktivaci ověří zápis i možnost
bezpečného cíleného úklidu; vytvoření jen přesného nakonfigurovaného názvu,
nikoli automatické hádání názvů nebo přístup do dalších složek.

Upload po serverové kontrole zapíše soubor do této složky jako vlastní MIME objekt.
DB metadata se označí jako připravená až po ověření APPEND a dohledání identity.
Koncept po reloadu/restartu obnoví přílohy z DB odkazů na IMAP, lze je stáhnout
nebo odebrat. Optimistický zámek chrání souběžné editace.
Při výpadku IMAPu nelze novou přílohu potvrdit jako uloženou.

Přenos může krátce používat bounded RAM a dočasný upload soubor frameworku,
který se po úspěchu, chybě nebo opuštění odstraní. Nejde o archiv ani cache;
po potvrzení uploadu je jediná trvalá kopie na IMAPu. Žádné ukládání bajtů
do DB ani kvůli přežití restartu. Nedokončený upload uživatel zopakuje.

### Neměnný outbox bez příloh v DB

Při výslovném Odeslat připravit stabilní Message-ID, Date, hranice MIME,
tělo, adresáty a přesné přílohy. Zapsat kompletní neměnnou MIME zprávu
do spravované IMAP složky a ověřit ji. Teprve poté atomicky připojit ověřený
objekt k aktuální verzi konceptu, zmrazit koncept a vytvořit Oban úlohu.
Síťové operace nesmí probíhat pod dlouhou DB transakcí či globálním zámkem.

Zápis IMAP a DB nejsou jedna transakce. Použít stabilní identitu operace,
rezervaci/verzi přípravy a zotavení po pádu. Při timeoutu APPEND nejprve
dohledat a ověřit objekt; neopakovat naslepo zápis ani nevytvořit druhou
odesílací úlohu. Zastaralá příprava nesmí odeslat obsah mezitím upraveného konceptu.

Pro nové zprávy s přílohami bude `outgoing.raw` NULL a autoritativním zdrojem
přesných MIME bajtů bude výhradně ověřený IMAP objekt. Doplnit DB omezení
„outbox s přílohami nesmí mít raw“ a jedinou validační hranici, která zabrání
zápisu multipart obsahu příloh také nepřímou cestou. Starší textové raw záznamy
zůstanou čitelné beze změny. Zohlednit historii, HTML tělo a materializaci.

Worker nejprve načte a ověří neměnné MIME z IMAPu mimo DB transakci.
Teprve těsně před SMTP provede stávající trvalý claim daného pokusu.
Předchozí chybu načtení nelze označit jako nejasný výsledek SMTP.
Po claimu zachovat dnešní ochranu proti druhému odeslání a stav unknown
při nejasném výsledku. SMTP, opakování i kopie do Odeslané pošty používají
stejné bajty; nikdy je znovu neskládají z upraveného konceptu.

Sent-copy režimy server/imap, hledání kopií, import deduplikace a lokální
materializace musí podporovat nové velikosti i IMAP zdroj raw.
SMTP accepted neznamená doručení. Selhání uložení kopie nesmí spustit druhé SMTP.
Při nedostupnosti zdroje není přípustné odeslat zprávu bez chybějící přílohy.

### Úklid spravované složky

Mazat jen vlastní ověřené objekty přes cílené UID STORE + UID EXPUNGE
s kontrolou UIDVALIDITY a identity. Žádné globální EXPUNGE, CLOSE ani
automatické mazání Inbox/Sent. UIDPLUS/IMAP4rev2 je pro bezpečný úklid nutná
provozní podmínka; bez ní funkci s přílohami nepovolit.

Navržený úklid:
- odebrané soubory, zahozené koncepty a prokazatelné orphan objekty: po
  konzervativní ochranné lhůtě 7 dnů a kontrole, že na ně nic neodkazuje;
- živé koncepty: bez automatické expirace;
- queued/sending/unknown, nevyřešené opakování a neověřená Sent kopie:
  nikdy automaticky nemazat;
- přijatá zpráva: zmrazený objekt odstranit až po ověření přesné trvalé
  Sent kopie, převázání download metadat a ochranné lhůtě;
- nejasný APPEND nebo souběžná příprava: nejprve reconciliace, žádný odhad.

Úklid je idempotentní Oban práce; uvést provozní upozornění na zaplnění schránky.
„Jen IMAP“ přesouvá kapacitní nároky na mailserver, neruší je.
Uchování nevyřešených zpráv má přednost před agresivním úklidem.

## UI a efektivita

V otevřené zprávě seznam názvů, velikostí a tlačítko Stáhnout. V editoru
Přiložit soubory, průběh uploadu, potvrzení uložení na IMAP a odebrání.
Při limitu nebo výpadku konkrétní srozumitelná chyba; zbytek konceptu se neztratí.
Po dobu uploadu/přípravy zabránit odeslání neúplné sady.

Riziko N+1: žádné DB či IMAP volání na každý řádek pošty. Přehledy používají
stávající agregaci a has_attachments; metadata otevřené zprávy jeden hromadný dotaz,
IMAP jen po otevření manifestu/kliknutí/uploadu. Přidat test počtu SQL dotazů.
Při realizaci případné odhalené N+1 oznámit a navrženou změnu schválit podle AGENTS.md.

## Postup realizace

- [x] Ověřit aktuální main a navazující plán editoru/podpisu; zachovat HTML/text
      a historii, nevytvářet druhou paralelní cestu odesílání.
- [x] Doplnit metadata a IMAP objektový lifecycle, migrace a DB pojistky.
- [x] Rozšířit IMAP adaptér a MIME manifest/dekódování, limity, kontrolu identity.
      Aktuální dokumentaci knihoven ověřit dle AGENTS.md.
- [x] Upravit import velkých zpráv, batch/paměťové meze a backfill.
- [x] Přidat autorizované stažení v obou pohledech a metadata starších zpráv.
- [x] Přidat upload do spravované složky a obnovu konceptů.
- [x] Změnit přípravu/claim outboxu, SMTP, materializaci a Sent copies
      tak, aby žádná příloha neprošla do DB.
- [x] Implementovat reconciliaci a bezpečný cílený úklid.
- [x] Doplnit automatické testy a dokumentaci MAILBOX_SYNC.md.
- [ ] Vyhodnotit GitHub CI a provést izolovaný IMAP/SMTP pilot včetně paměti,
      kvóty, limitu 15 MB, restartu a úklidu. Nové uploady zůstávají výchozím
      nastavením vypnuté; povolit až po provozním ověření.

## Ověření a podmínky dokončení

- MIME: více příloh, vnořené multiparty, inline, message/rfc822, názvy s diakritikou,
  base64/quoted-printable, prázdný soubor, poškozené MIME, limit velikosti/počtu.
- Databáze: použít fixture s rozpoznatelnými bajty přílohy a prověřit uložené
  message/draft/outbox/job hodnoty proti raw i base64 obsahu. Ověřit raw NULL
  u outboxu s přílohami a DB constraint, ne pouze test názvů polí.
- IMAP scripted TLS: BODY.PEEK nezmění přečtenost, validace UIDVALIDITY a
  zdrojové identity, chybějící UID, jiná zpráva, timeout, nejasný APPEND,
  bezpečné opakování a UIDPLUS úklid pouze vlastních objektů.
- UI/controller: PIN i rozsah rezervace, nelze stáhnout cizím ID/složkou,
  vždy download bez náhledu, bezpečný název a hlavičky, výpadek IMAP.
- Koncept: reload/restart a souběžné okno, odebrání, zahození, pád mezi
  APPEND a DB commitem, překročení limitu a odstranění upload temp souborů.
- Outbox: žádné odeslání před ověřením snapshotu; stabilní MIME pro retry i Sent;
  přerušení před/po claimu, accepted/failed/unknown; opakovaný worker
  ani selhání kopie neodešle druhý mail.
- Import: starší chyby nad 2 MB, zachování fingerprintů a deduplikace,
  respektování smazaných zpráv a paměťových mezí, žádné N+1.
- Regrese stávajících zpráv bez příloh, legacy raw, HTML/podpisů a Sent režimů.
- Ruční pilot pouze na izolované skutečné IMAP/SMTP schránce: soubor u
  limitu 15 MB, restart, kvóta, přesun/smazání zprávy, uložení Sent kopie a úklid.
  Provider limity a reálné chování APPEND ověřit, nejsou doložené jen unit testy.

Lokální testy se podle AGENTS.md standardně nespouštějí; výsledek CI ověří uživatel.
Tento plán testy ani pilot nespustil a netvrdí jejich úspěch.

## Nasazení, otevřené provozní body a rizika

Implementace vyžaduje migrace metadata/odkazů a úpravu nullable raw/constraintů,
explicitní konfiguraci spravované složky (návrh MAILBOX_ATTACHMENTS_FOLDER),
zapnutí funkce až po ověření schopností a limitů serveru.
Textová pošta musí fungovat i s vypnutou funkcí příloh.

Před pilotem zjistit konkrétní jméno složky, SMTP/IMAP velikostní limity,
kvótu a schopnosti UIDPLUS. Jsou to provozní hodnoty, nikoli otevřený produktový rozsah.
Technické návrhy 20 souborů / 23 MB raw / 7 dnů ověřit v implementaci a dokumentovat.

Smazání zdroje na serveru znamená možnou ztrátu dostupnosti přílohy;
nejde o archiv. Při změně hesla/účtu nebo výpadku IMAPu nejdou přílohy stáhnout
ani odeslat. Neodeslané a nejasné objekty mohou spotřebovávat kvótu.
Rollback na starou aplikaci s raw-only outboxem není bezpečný s rozpracovanými
novými záznamy: nejprve vypnout nové uploady, vyřešit pending/unknown a zachovat
serverové soubory i metadata. Do DB je kvůli rollbacku nepřevádět.

## Průběh implementace a předání

1. Ověřen skutečný `AGENTS.md`, čerstvě stažený `origin/main` na `61c6718`
   a otevřený, nesloučený PR #194 (`4d08af4`). Větev implementace vznikla z main;
   plán byl převzat bez slučování dokumentačního PR. Přečten plán editoru/podpisu
   a zachována jeho cesta RichText, HTML historie a poslední hodnoty formuláře.
2. Migrace `20261204170000_add_mail_attachments.exs` přidává manifesty výskytů,
   metadata příloh a spravované objekty. `outbox.raw` je nullable, DB kontroluje
   IMAP zdroj a zakazuje přílohové MIME také při podvrženém has_attachments.
   Metadata odchozího obsahu jsou explicitní allowlist; bajty patří jen na IMAP.
3. `AttachmentMIME` před kanonickým parserem omezuje raw, text, počet a hloubku
   MIME částí; dekóduje přenosové kódování a RFC názvy. Stávající kanonický
   fingerprint se nemění. Importuje se jedna zpráva do 23 MB, přílohy celkem
   do 15 000 000 B / 20 souborů, text do 500 000 B, struktura do 100 částí / 12 úrovní.
4. PINem chráněné stažení funguje v obou čtečkách, zdrojové zprávě i konceptu.
   Staré manifesty se doplňují pouze při otevření; před uložením se ověřuje původní
   fingerprint. Download používá BODY.PEEK[part], UIDVALIDITY, identitu účtu,
   velikost a SHA-256. Alternativní zdroj musí mít vlastní ověřený manifest.
5. Upload používá dočasný soubor LiveView a poté IMAP objekt. Při chybě se upload
   spotřebuje a framework odstraní temp soubor; text konceptu zůstává.
   Server znovu kontroluje velikost/počet a optimistickou verzi při připojení.
6. Outbox připravuje a ověřuje IMAP snapshot mimo DB transakci. Identita operace
   vychází z konceptu/verze/potvrzeného obsahu a hashů souborů; hranice MIME
   jsou stabilní, původní Date se obnovuje z rezervace. Atomické připojení ověřuje
   verzi konceptu a vytváří jedinou úlohu. Pád/nejasný APPEND vede pouze k hledání,
   nikoli dalšímu automatickému APPEND. Jednoznačné odmítnutí lze opakovat.
7. Worker načítá přesný snapshot před trvalým SMTP claimem. Výpadek IMAPu nechá
   zprávu queued a zobrazí důvod; nevytváří unknown SMTP. SMTP a Sent kopie čtou
   stejný zdroj. Textové legacy raw zůstává podporované, bez rekonstrukce MIME.
8. Reconciler zpracovává nejvýše pět nejistých objektů a pět kandidátů úklidu.
   Krátký claim deleting brání souběžnému připojení během mazání; síť se provádí
   mimo transakci. Živé koncepty a nevyřešený outbox pinují zdroj. Snapshot
   accepted se uvolní až po ověřeném importu Sent kopie a převázání download metadat;
   následuje ochranná lhůta 7 dnů. Maže se pouze ověřený UID v nakonfigurované
   spravované složce přes UID EXPUNGE. Nejisté nenalezené objekty zůstávají zachované.

### Ověření a provozní odchylky

- Přidány testy MIME, limitu 15 MB, binárních bajtů a RFC názvů, databázového
  zákazu raw, nepřítomnosti raw/base64 obsahu v tabulkách, IMAP výpadků a identity,
  nejistého APPEND, stejných bajtů SMTP/Sent, převázání zdrojů, bezpečného úklidu,
  konstantních SQL dotazů, PINu, scope, hlaviček downloadu a LiveView uploadu.
  Při prvním předání se lokální testy nespouštěly; následná oprava CI a její
  lokální ověření jsou zaznamenané níže. Výsledek nového CI ověří zadavatel.
- Ověřen formatter, kompilace bez aplikačních varování a build assetů na
  Elixir 1.20.4 / OTP 29.1. npm používá dočasnou cache v /tmp;
  závislosti ani lockfile se nemění. Při prvním předání se migrace lokálně
  nespouštěla; následná oprava používá projektový alias mix test včetně migrací.
- API uploadu porovnáno s dokumentací LiveView přes Context7 a připnutou verzí
  v deps; MIME parametry/dekódování s připnutými zdroji mail 0.5.2 / gen_smtp 1.3.0.
  Nejsou přidané nové knihovny ani JavaScript.
- Přehledy nemají nové dotazy po řádcích ani IMAP načítání. Metadata a jejich
  objektové zdroje editoru se načítají hromadně; test počítá SQL pro 1 a 20 příloh.
- Správce předem vytvoří přesnou spravovanou složku a nastaví
  `MAILBOX_ATTACHMENTS_FOLDER`. Aplikace nevytváří ani nehádá složky.
  Nové uploady povoluje samostatné `MAILBOX_ATTACHMENTS_ENABLED=true` (výchozí false).
  První zápis vyžaduje UIDPLUS/IMAP4rev2 a potvrzený read-write SELECT.
- Provozní pilot, reálné timeouty, paměťové špičky a kvóta nebyly ověřeny:
  v prostředí není izolovaný IMAP/SMTP účet. Produkční schránka nebyla použita.
- Zbývá: zadavatel ověří CI, následně izolovaný pilot podle scénářů výše.
  Rollback na raw-only aplikaci je se snapshoty nepodporovaný; nejprve vyřešit
  pending/unknown a zachovat IMAP data i metadata. Bajty se do DB nepřevádějí.


### Následná oprava CI (04.12. 2026)

Job `145205432828` v běhu `47380061555` ověřoval head `3a29e65` přes merge
commit `b5294fe` s main `61c6718`. Formátování a kompilace prošly, 17 Elixir
scénářů selhalo; navazující browserové kroky byly přeskočené. Stejných 17 selhání
bylo reprodukováno lokálně na připnutém toolchainu.

Opravy:

- Datum MIME má sekundovou přesnost. Před zápisem do `mime_date` se normalizuje
  na mikrosekundovou přesnost požadovanou Ecto; hodnota data ani MIME se nemění.
  Původní chyba dumpu zastavila všechny uploady před vytvořením IMAP rezervace.
- `mail` 0.5.2 ponechává samostatný RFC 2231 parametr `filename*` pod složeným
  klíčem. Manifest jej nyní dekóduje včetně charsetu, preferuje rozšířený název
  před fallbackem a zachovává doslovné plus. Číslované continuations fungují dál.
- Neplatné base64 má jednotný výsledek `{:error, :invalid_encoding}`.
- Přidání/odebrání přílohy musí změnit verzi konceptu i bez úpravy jeho textových
  polí. `Repo.update(force: true)` zajistí spuštění optimistic_lock callbacku.
- Textové části označené rozšířeným `filename*` nebo `name*` se nepovažují za tělo
  zprávy. Regrese ověřuje, že jejich bajty zůstanou jen v downloadu, nikoli v DB
  metadatech těla. Kanonický fingerprint se nepřepočítává jiným algoritmem.

Lokálně prošlo **255 testů** příkazem:

```sh
MIX_ENV=test PGUSER=elixir PGPASSWORD='' mix test test/cozy_checkout/correspondence*_test.exs test/cozy_checkout_web/mail_attachment_test.exs test/cozy_checkout_web/correspondence_live_test.exs test/cozy_checkout_web/conversation_live_test.exs
```

Jde o cílenou reprodukci a regresi selhané funkce podle výjimky v AGENTS.md,
ne o celou aplikační sadu. Finální formátování a kompilace se kontrolují před
commitem. Celý CI job, browserové kroky a izolovaný IMAP/SMTP pilot se lokálně
nespouštěly; nový výsledek CI ověří zadavatel. Bez nové migrace či konfigurace.


### Oprava ověření uploadu a diagnostiky (04.12. 2026)

Po nasazení uživatel potvrdil složku `prilohy` v kořeni účtu a vznik IMAP objektu
po neúspěšném uploadu. To zužuje problém na ověření po APPEND nebo místní
potvrzení; skutečné odpovědi jeho serveru nejsou z vývojového prostředí dostupné.

Ve zdroji byl nalezen neukončený poslední řádek MIME a nezalomené base64 uploadu.
Test s adaptérem doplňujícím chybějící CRLF reprodukoval selhání přesného hashe
`attachment_identity_changed`. Nové uploady předem vytvářejí RFC 2045 řádky
nejvýše 76 znaků a závěrečné CRLF přes existující encoder mail 0.5.2.
Nesnižuje se ochrana hashů, nemění se již zmrazené objekty a APPEND se po nejasném
výsledku neopakuje naslepo.

Chybové kategorie se nyní přenášejí z IMAPu do UI a bezpečného logu; nejsou
sloučené s překročením limitu. Rozlišuje se chybějící složka, práva, UIDPLUS,
spojení, odmítnutý APPEND a neověřený obsah. Diagnostika nevypisuje serverové
odpovědi, přihlašovací údaje, názvy příloh, MIME ani text výjimek.

Lokálně prošlo **259 cílených testů** stejným příkazem poštovní regrese jako
v předchozí opravě. Přidány scénáře doplnění CRLF serverem, read-only/missing
folder, konkrétní UI chyba UIDPLUS a kontrola, že diagnostika neobsahuje citlivá
data. Cílené testy sloužily k reprodukci a opravě nahlášeného problému.
Výsledky nového GitHub CI ověří zadavatel; browserový ani skutečný IMAP/SMTP pilot
neproběhl. Bez nové migrace či konfigurace; složku není potřeba přesouvat.


### Dočasný lokální spool pro odchozí přílohy (04.12. 2026)

Uživatel nově povolil dočasný adresář aplikace, protože upload stále selhával
při ověřování zápisu do spravované IMAP složky. Nová výchozí cesta proto nevyžaduje
IMAP APPEND ani SEARCH při uploadu nebo zmrazení zprávy. Příchozí přílohy a pozdější
kopie do Odeslané pošty nadále používají IMAP.

- Migrace `20261204200000_add_local_mail_spool.exs` přidává typ úložiště a čas
  bezpečného smazání k existujícím objektovým metadatům. Historický název tabulky
  a FK se nemění. Existující řádky zůstávají typu imap; přílohy se do DB nekopírují.
- `MAILBOX_ATTACHMENTS_STORAGE` je výchozím nastavením local. Hodnota imap
  zachovává původní volitelný režim pro nové uploady; staré IMAP reference jsou
  čitelné i při novém lokálním režimu. Lokální přípravy mají vlastní stabilní
  identitu, takže je nezablokuje stará nevyřešená IMAP rezervace.
- `LocalSpool` používá soukromý adresář 0700 a soubory 0600, pouze UUID názvy.
  Zápis jde do exkluzivního dočasného souboru, sync a atomické publikace přes
  hard link bez přepsání existujícího cíle. Připravenost se potvrdí až po ověření
  SHA-256 z disku. Symbolické odkazy se nepoužívají jako zdroj ani při úklidu.
- DB stále obsahuje jen allowlist metadat. raw outboxu s přílohami zůstává NULL.
  Worker před SMTP claimem načte a ověří místní MIME; změny konceptu je nemění.
  SMTP a Sent kopie používají stejné bajty. Chybějící či poškozený soubor nikdy
  nevede k odeslání zprávy bez přílohy ani k opakování již přijatého SMTP.
- Reconciler obnoví publikovaný soubor po pádu před označením rezervace jako
  ready. Živé koncepty, queued/sending/unknown/failed a neověřená Sent kopie
  zdroj pinují. Po importu ověřené Sent kopie se download metadata převážou na
  IMAP, uvolní se i soubory zmrazeného konceptu a místní data uklidí další běh.
  Odebrané soubory a nepotřebné rezervace mají ochrannou lhůtu 7 dnů.
- Cesty úklidu berou krátký DB claim a znovu kontrolují reference; filesystem I/O
  je mimo transakci. Hromadné převázání/retirement nepřidává dotazy na každý soubor.
- Nasazení vyžaduje migraci a soukromý zapisovatelný volume na
  `/app/var/mail-spool` (Docker výchozí `MAILBOX_ATTACHMENTS_SPOOL_DIR`). Bez volume
  přežije obsah restart procesu, ale ne výměnu kontejneru. Všechny instance/workery
  musí sdílet stejný spool. Mimo Docker je výchozí adresář v System.tmp_dir!().
- Předchozí neověřené IMAP objekty se nepřepisují ani nemažou naslepo; nové soubory
  obsluha znovu nahraje. Pro lokální režim není potřebné MAILBOX_ATTACHMENTS_FOLDER
  ani UIDPLUS; nastavení schránky pro import a Sent kopie zůstává stejné.

Přidány testy lokálního uploadu a reloadu při nedostupném IMAPu, shodných SMTP/Sent
bajtů, chybějících/cizích/poškozených souborů, práv souborů, symlinků, obnovy
rezervace, ochrany nevyřešených pokusů, nefunkčního adresáře a přechodu ze staré IMAP
přípravy. Lokálně prošlo 268 cílených testů poštovní regrese včetně všech devíti nových
spool scénářů; byly spuštěny pro reprodukci a opravu nahlášeného problému.
Prošlo celoprojektové formátování, kompilace bez aplikačních varování a diff check.
Provozní IMAP/SMTP pilot a Docker build se v této změně neprovádějí;
CI a nastavení volume ověří zadavatel. Rollback na aplikaci bez lokálního backendu
není bezpečný s novými objekty; nejprve vyřešit frontu a zachovat spool i metadata.
