# Přílohy pošty výhradně na IMAPu

- Stav: připraveno jako plán; implementace nezahájena
- Vytvořeno: 2026-12-04
- Aktualizováno: 2026-12-04
- Podklad: main `61c671831e695552ef825e02ffd559b117c55b06`
- Dokumentace: [MAILBOX_SYNC.md](../integrations/MAILBOX_SYNC.md)

## Cíl a potvrzený rozsah

Obsluha stáhne přílohu příchozí i importované odeslané zprávy a přiloží soubor
k nové zprávě či odpovědi. Stažení funguje v globální poště i u rezervace.
Náhled PDF/obrázků není součástí. Důležité soubory si obsluha archivuje ručně.

Obsah příloh zůstává trvale pouze na mailserveru. Nikdy se nezapisuje do databáze:
ani jako binary/base64, součást raw MIME, JSON, Oban argumentů nebo diagnostiky.
Žádný objektový storage, lokální archiv, trvalá disková cache ani ukládání k rezervaci.
Databáze smí obsahovat metadata, identifikátory a kontrolní hashe.
Textová/HTML těla běžných zpráv a konceptů zůstávají uložena současným způsobem.

## Rozhodnutí uživatele

| Datum | Rozhodnutí | Zdroj |
| --- | --- | --- |
| 04.12. 2026 | Příjem i odesílání příloh | Odpověď v tomto zadání |
| 04.12. 2026 | Pouze stažení, bez náhledů | Odpověď v tomto zadání |
| 04.12. 2026 | Metadata v DB povolena, obsah příloh nikdy | Zadání a odpověď |
| 04.12. 2026 | Samostatná IMAP složka spravovaná aplikací včetně úklidu vlastních opuštěných konceptů | Odpověď |
| 04.12. 2026 | Součet příloh jedné zprávy nejvýše 15 MB před MIME zakódováním | Odpověď |

Pro implementaci znamená 15 MB přesně 15 000 000 dekódovaných bajtů.
Limit platí i na jeden soubor; celkový limit se kontroluje serverem při uploadu
i při potvrzení odeslání. Rozumný počáteční limit je nejvýše 20 příloh.
Počet, retenční lhůty a technické limity níže jsou návrhy realizace, nikoli další
uživatelem výslovně zvolené požadavky.

## Současná implementace a důsledky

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

- [ ] Ověřit aktuální main a navazující plán editoru/podpisu; zachovat HTML/text
      a historii, nevytvářet druhou paralelní cestu odesílání.
- [ ] Doplnit metadata a IMAP objektový lifecycle, migrace a DB pojistky.
- [ ] Rozšířit IMAP adaptér a MIME manifest/dekódování, limity, kontrolu identity.
      Aktuální dokumentaci knihoven ověřit dle AGENTS.md.
- [ ] Upravit import velkých zpráv, batch/paměťové meze a backfill.
- [ ] Přidat autorizované stažení v obou pohledech a metadata starších zpráv.
- [ ] Přidat upload do spravované složky a obnovu konceptů.
- [ ] Změnit přípravu/claim outboxu, SMTP, materializaci a Sent copies
      tak, aby žádná příloha neprošla do DB.
- [ ] Implementovat reconciliaci a bezpečný cílený úklid.
- [ ] Doplnit testy, dokumentaci MAILBOX_SYNC.md a izolovaný IMAP/SMTP pilot.
      Zapnout odesílání příloh až po dokončení celé outbox cesty.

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

## Předání

- Hotovo: ověřen výchozí kód, vyjasněn rozsah a uložen plán.
- Zbývá: celá implementace, CI a izolovaný provozní pilot.
- Blokuje: nic pro plán; provozní schopnosti serveru ověřit před zapnutím.
- Nejbližší krok: po samostatném zadání realizace ověřit nový main a připravit
  datový model spolu s životním cyklem IMAP objektů a testy výpadků.
- Tento PR obsahuje pouze dokumentaci a nezapíná ani neimplementuje přílohy.
