# E-mailová komunikace u rezervace

- Stav: etapy 1–5 a ruční etapa 6a sloučené; sloučené také odesílání bez dialogu a výslovné mazání pošty; další implementace je volitelná AI extrakce 6b, potom etapy 7 a 8. Merge sám nepotvrzuje nasazení ani ostré ověření.
- Vytvořeno: 2026-12-02
- Aktualizováno: 2026-12-04
- Související dokumentace: [E-maily hostům](../features/GUEST_EMAILS.md), [Fakturace ubytování](../features/BILLING.md)
- Původní ověřený základ: hlavní větev na commitu 72da97498f63b6c0e793b147b05769abb724bfd9
- Základ další práce: `origin/main` na `01556e1` po sloučení [PR #187](https://github.com/michalhorcic/cozy-checkout/pull/187); před implementací znovu načíst aktuální main.

## Aktuální stav po merge k 04.12. 2026

Ověřený main `01556e1` obsahuje #183/#184 (SMTP a kopie), #185 (AI odpovědi),
#186 (kontakty a samostatný e-mail) a #187 (ruční založení rezervace, odesílání bez
dialogu a mazání). Souhrn, checklist a předání níže jsou aktuální zadání; záznamy
v části **Historie implementace a ověření** popisují stav v době jednotlivých dodávek.

| Etapa | Skutečný stav |
| --- | --- |
| 1 — vstupy, synchronizace, nepřečtenost | Dokončeno včetně lokální přečtenosti a hromadných počtů. |
| 2 — vlákna | Dokončeno včetně předmětu/kontaktu, historické pošty, dvoupanelového UI, přímých akcí a přiřazení celého vlákna z #182. |
| 3 — vyřízení a připomenutí | Dokončeno; nezávislé na přečtenosti. |
| 4 — ruční odpovědi a šablony | Implementováno: koncepty, šablony, SMTP, trvalý outbox a propojení IMAP kopie. Ostré SMTP zadavatel ověřil; chybějící serverovou kopii řeší navazující IMAP APPEND. |
| 5 — AI návrh odpovědi | Implementováno: omezený kontext, záměr, náhled s upozorněním, výslovné převzetí svázané s verzí konceptu. |
| 6a — ruční založení rezervace | Dokončeno a sloučeno v #187: stávající formulář, výběr zdrojů, atomické přiřazení, připravený host a idempotence. |
| Doplňky pošty | Sloučeno v #187: odesílání bez dalšího dialogu, kontrola předmětu, výslovné místní a cílené serverové smazání, ochrana před reimportem a úklid irelevantní pošty. |
| 6b — AI předvyplnění nové rezervace | **Nejbližší další implementace.** Zatím není implementováno. |
| 7 — souhrny dohod a otázek | Zbývá po 6b. |
| 8 — návrhy změn existující rezervace | Zbývá po 7. |
| Provozní pilot | Testovací transporty pokryté; SMTP je ověřené zadavatelem; ostré ověření kopie a kvality AI zůstává na zadavateli, retenční parametry zůstávají otevřené. |

Aktuální pravidla mají přednost před původními návrhy níže: nic se automaticky
nepřiřazuje. Shodný normalizovaný předmět a kontakt mohou podle implementovaných
omezení seskupit vlákno, ale nikdy tím nevzniká přiřazení k pobytu. Samotné smazání či přesun
na serveru neodstraňuje místní kopii. Výjimkou je výslovná místní akce **Smazat**
z #187: trvale odstraní místní obsah a samostatnou úlohou jeho známé serverové
kopie. Neměnný outbox zůstává chráněný; technický otisk brání reimportu. Platný potvrzený návrh dovoluje i dokončený
pobyt, běžné ruční hledání jen upcoming/active.

Zadavatel pro etapu 4 zvolil **SMTP stejné schránky**. Původní předpoklad, že
kopii do Odeslané pošty ukládá poskytovatel automaticky, ostrý test vyvrátil.
Sloučená oprava #184 přidala samostatný IMAP APPEND. Původní návrh vyžadoval před odesílacím PR ověření identity,
TLS, Message-ID/References a kopie na izolovaném účtu.
Zadavatel následně potvrdil, že izolovaný účet nemá, a výslovně schválil implementaci
s falešným transportem a vlastním následným testem na ostré schránce. Toto rozhodnutí
nahrazuje původní blokující podmínku izolovaného účtu; detaily dodávky 4b jsou níže.

## Nejbližší krok: etapa 6b — AI předvyplnění nové rezervace

Navázat na hotovou ruční cestu 6a, nikoli znovu vytvářet formulář, hosta nebo
odesílání. **AI pouze nabídne hodnoty s citacemi; stávající ruční uložení zůstane
jedinou akcí, která založí hosta/rezervaci a přiřadí vybrané zprávy.**

1. Prozkoumat `BookingCreations`, `MailBookingLive`, `MailBookingSourcesComponent`
   a `BookingLive.FormComponent` včetně odloženého vytvoření hosta. Pro API navázat
   na vzory `ReplyAI` a `ReplySuggestions` (Req, Responses API, strict JSON,
   `store: false`, bez nástrojů a automatického retry). Samotná extrakce v kódu zatím není.
2. Před implementací určit model, samostatné zapnutí/config, rozsah osobních údajů,
   počet/délku vybraných zpráv, timeout a nákladové limity. `gpt-5.4-mini` je již
   zavedený pro odpovědi, ale schválený rozsah etapy 5 není automaticky souhlasem
   s rozšířeným kontextem extrakce. Přílohy a nepotřebné údaje vynechat; konkrétní
   hromadné načítání předložit ke schválení N+1 podle AGENTS.md.
3. Z výslovně vybraných zpráv nabídnout kontakt, termín, počty hostů, stravování
   a poznámky. Každou hodnotu svázat s existujícím ID zdroje a ověřitelnou citací;
   označit nejistotu a rozpory. Neodhadovat chybějící rok ani nepotvrzenou dohodu,
   nerozpoznávat totožnost hosta jen podle domény. E-maily jsou nedůvěryhodná data.
4. Zobrazit oddělený upravitelný návrh a výslovné převzetí hodnot. Návrh svázat se
   snímkem formuláře a výběru zdrojů, aby nepřepsal ruční úpravy během generování.
   Před převzetím ověřit také dostupnost zdrojů, jejich přiřazení a případné smazání.
   AI nesmí ukládat, přiřazovat, odesílat ani zasahovat do fakturace.
5. Zachovat idempotenci a atomické uložení 6a. Timeout, odmítnutí a chybný výstup
   ponechají formulář i běžné ruční založení funkční. Připravit testy přes Req.Test
   pro rozpory, citace mimo zdroje, podvržené instrukce, chybějící údaje, souběžné
   úpravy, změnu výběru a smazání zdroje; žádné skutečné API, účetní nebo SMTP operace.

**Hotovo pro 6b:** obsluha zkontroluje návrh a zdroje, výslovně převezme vybrané
hodnoty a dokončí původní formulář; opakování nevytvoří duplicity a výpadek AI
neblokuje ruční cestu. Potom pokračovat [etapou 7](#7-přehled-dohod-a-otevřených-otázek)
a [etapou 8](#8-návrh-změny-existující-rezervace-ze-zprávy).
Souhrny musí reagovat i na smazání zdrojů a nesmějí znovu zveřejnit odstraněný obsah.

## Problém a očekávaný výsledek

Při otevření rezervace chce obsluha vidět, co host nebo škola napsali a co jim Jindřichův dům odpověděl. Dnes musí příslušné zprávy hledat v eM Clientu. Po dodání první verze půjde v detailu rezervace otevřít text přiřazených příchozích i odchozích zpráv, ručně opravit přiřazení a dohledat dosud nepřiřazenou zprávu.

## Původní výchozí stav (02.12. 2026)

- BookingLive.Show načítá GuestEmails.list_booking_deliveries a v detailu už má sekci **Komunikace**. Ta eviduje předmět, příjemce a stav rozesílky z Cozy Checkoutu. Dokumentace výslovně rozlišuje přijetí zprávy poskytovatelem od doručení. Historická metadata sama neobsahují text zprávy.
- Bookings.CommunicationSummary hromadně počítá stavy uvítacích a fakturačních e-mailů pro přehled rezervací. Zobrazení korespondence na tento výpočet nenavazuje.
- Rezervace má termín a vazbu na hosta s kontaktním e-mailem. E-mail kontaktní osoby školy nemusí být stejný jako e-mail hosta na rezervaci.
- Zdrojem korespondence má být existující schránka Jindřichova domu. Dostupnost složek a skutečné ukládání zpráv z eM Clientu do serverové složky Odeslaná pošta se ověří v pilotu.

## Původní rozsah první verze

Jedna schránka, její Doručená a Odeslaná pošta, omezená počáteční historie, stránkovaná časová osa v detailu rezervace, vyhledávání nepřiřazených zpráv, ruční přiřazení a konzervativní návrhy přiřazení s ručním potvrzením. Přílohy se zobrazí jako informace o jejich existenci, originál zůstává dostupný ve schránce. Odpovědi se dál píšou v e-mailovém klientu. Kontextové návrhy a souhrny přes OpenAI API jsou navazující etapa.

## Navržené řešení

### Komunikace v administraci

- Rozšířit existující sekci **Komunikace** o časovou osu. U zprávy zobrazit směr, datum a čas, odesílatele, příjemce a předmět. Text načíst až při rozbalení zprávy. Použít český formát data a místní čas. Zobrazit prázdný stav, průběh prvního importu a čas poslední úspěšné synchronizace.
- V časové ose umožnit odpojení i přesun zprávy k jiné rezervaci. Pro skupinu zpráv lze nabídnout hromadné přiřazení po náhledu; jednotlivé zprávy musí jít opravit samostatně.
- Přidat admin přehled nepřiřazených zpráv s vyhledáváním podle adresy, předmětu a data. Odtud přiřadit zprávu k rezervaci vyhledané podle jména či termínu nebo ji označit jako nerelevantní. Historii rozesílky aplikace zobrazit pod vlastním označením v téže sekci. Dvojici záznamů spojit pouze při spolehlivém společném identifikátoru, pokud jej zdroje poskytují.
- Časovou osu filtrovat podle rezervace přímo v databázi, stránkovat stabilně podle času a ID. Související záznamy načíst hromadně; při vykreslení seznamu nesmí přibývat jeden dotaz na každou zprávu.

### Načítání schránky

- Oban úloha periodicky čte explicitně povolené složky přes IMAP s TLS. Polling, ruční obnovení a první import používají stejný mechanismus. IMAP operace neoznačují zprávy jako přečtené ani nemění obsah schránky. Uživatelské jméno, heslo a parametry připojení dodat prostředím Coolify. Chybějící konfigurace funkci vypne.
- Ukládat samostatný kurzor pro účet, složku a UIDVALIDITY. Místní zprávu oddělit od výskytu ve složce, který má unikátní klíč účet/složka/UIDVALIDITY/UID. Při změně UIDVALIDITY znovu načíst povolený rozsah a provést deduplikaci. Pro různé výskyty téže zprávy použít Message-ID společně s ověřením shody obsahu. U zpráv bez ID použít otisk stabilních hlaviček a obsahu. Kolize různých zpráv se stejným Message-ID nesmí zahodit obsah.
- Uložit zprávu a posun kurzoru ve stejné transakci nebo posunout kurzor až po bezpečném uložení dávky. Opakování importu musí být idempotentní. Jeden worker vlastní synchronizaci dané složky; při chybě naváže od uloženého bodu. Trvale nečitelné zprávy zaznamenat bez obsahu do přehledu chyb tak, aby šly zkusit znovu a neblokovaly následující zprávy. Import omezit časovým rozsahem, velikostí a počtem zpráv v dávce.
- Dekódovat hlavičky, adresy a znakovou sadu MIME. Preferovat text/plain. U čistě HTML zpráv převést obsah na prostý text. Text vykreslit escapovaný, bez vzdálených obrázků a bez ukládání příloh do aplikace. Schémata oddělí obsah zprávy, zdrojový výskyt a přiřazení k rezervaci. Strany komunikace uložit strukturovaně. Vazby evidují původ rozhodnutí a důvod přiřazení.

### Přiřazování

MVP přiřazuje jednu zprávu nejvýše k jedné rezervaci. Rozhodnutí je dohledatelné a ruční oprava nebo odpojení má přednost při všech dalších průchodech.

| Vodítko | Chování |
| --- | --- |
| In-Reply-To nebo References navazuje na přiřazenou zprávu | Nabídnout návrh k ručnímu potvrzení při jediné shodě a bez rozporu v rozpoznaném termínu nebo dalších jednoznačných vodítkách. Pokud nelze v opakované komunikaci školy spolehlivě vyloučit nový pobyt, nabídnout návrh. Podobný předmět sám vazbu nezakládá. |
| Přesný e-mail kontaktní osoby | Použít protistranu podle směru zprávy. Nabídnout návrh k ručnímu potvrzení jen v konfigurovaném časovém okně při jedné relevantní rezervaci a bez rozporu. |
| Ručně ověřená školní doména | Nabídnout návrh k ručnímu potvrzení jen při jedné relevantní rezervaci a druhém vodítku, například odpovídajícím termínu. Domény běžných veřejných schránek se pro doménové návrhy nepoužijí. |
| Více pobytů, přeposlání, rozporné údaje nebo žádná shoda | Zprávu předat do přehledu k ručnímu přiřazení. Zobrazit případné kandidáty a důvod návrhu. |

Vyhledávání kandidátů zohlední termíny, explicitní kontakty, ověřené domény a stav rezervace. Automaticky vyloučí zrušené a soft-deleted rezervace. Aktivní časové okno se vyhodnotí vůči datu zprávy, aby import starší korespondence neposílal zprávy do současného pobytu. Identitu školy propojit s existujícím záznamem hosta, pokud to jeho model umožňuje; jinak přidat minimální mapování ověřených kontaktů v kontextu korespondence. U přeposlané zprávy může citovaný odesílatel přispět k návrhu. Aplikace nebude z jednoho ručního přiřazení sama odvozovat pravidlo pro celou doménu.

### Navazující OpenAI API

1. Původní doplňkový námět mimo nejbližší sled 6b → 7 → 8: AI návrh přiřazení nejasné zprávy. Aplikace by nejprve vyhledala omezenou množinu kandidátů. Model dostane jen potřebný výřez zprávy a minimum údajů o kandidátech. Výstup obsahuje ID z nabídnuté množiny nebo žádnou shodu, důvod a citaci relevantní pasáže. Aplikace výstup ověří a nabídne k ručnímu potvrzení.
2. V detailu rezervace přidat souhrn na vyžádání. Uvést, co je potvrzené, co skupina nově navrhuje a kde čekáme na odpověď. Každý závěr odkázat na konkrétní zprávu. Nová zpráva nebo změna přiřazení označí uložený souhrn za neaktuální.
3. Pro výpadek modelu zůstává dostupná celá časová osa a ruční přiřazení. Text e-mailu se zpracovává jako externí vstup. Model nedostane akce k odeslání e-mailu, změně rezervace ani práci s fakturací. Před zapnutím se určí rozsah údajů posílaných do API a vynechají se přílohy a zbytečné osobní údaje.

## Nejbližší navazující etapy

Etapy 1–5 a ruční část 6a jsou dokončené. Níže zůstává jejich věcný rozsah pro
orientaci a regresní kontroly; jejich dokončené kroky se znovu neimplementují.
Další pořadí je **6b → 7 → 8**, s konkrétním prvním postupem v části
**Nejbližší krok** výše. Nasazení a ostré ověření se evidují odděleně od implementace.

### 1. Vstupy do komunikace, rychlá synchronizace a nepřečtená pošta

- V seznamu rezervací přidat u pobytu odkaz přímo do jeho komunikace a odznak počtu nepřečtených příchozích zpráv. Otevření má rovnou zobrazit sekci Komunikace a zachovat kontext návratu do seznamu.
- Na hlavním přehledu administrace přidat vstup do pošty, celkový počet nepřečtených a samostatný přístup k nepřiřazeným zprávám. Kliknutí na počet otevře odpovídající filtr; počty platí pro celou nabídku, nikoli jen aktuální stránku.
- Nabídnout rychlé spuštění synchronizace ze seznamu rezervací i hlavního přehledu. Použít stávající Oban úlohy a ochranu před duplicitami, ukázat čekání/běh/chybu a čas poslední úspěšné dávky. Synchronizace načítá povolené složky účtu; nevytvářet samostatný import pro každý řádek rezervace. Po dokončení obnovit odznaky bez reloadu stránky.
- Před implementací rozhodnout význam nepřečtenosti: lokální přečtení v Cozy Checkoutu versus serverový IMAP příznak `\Seen`. Doporučený začátek je samostatný lokální stav sdílený obsluhou, protože admin PIN nemá identity jednotlivých uživatelů. Případný serverový stav zobrazovat odděleně; import a otevření zprávy dál nemění schránku. Určit také výchozí stav počátečního historického importu, aby stará pošta nezahltila odznak nové pošty.
- Počítat jedinečné logické příchozí zprávy, ne výskyty ve složkách; irelevantní zprávy a odchozí poštu do odznaku nezahrnovat. Lokální přečtení zachovat při opakovaném importu, přesunu a změně UIDVALIDITY. Označit přečtení až při zpřístupnění textu a nabídnout explicitní označení přečtené/nepřečtené. Souhrny a odznaky načítat hromadně bez N+1, se stávající ochranou admin PINem.

**Podmínka dokončení:** ze seznamu rezervací i hlavního přehledu se jedním kliknutím dostanu k odpovídající poště, vidím správný počet nepřečtených a mohu spustit synchronizaci. Přečtení změní správné odznaky; opakovaný import je neobnoví a kopie téže zprávy počet nezvýší. Stav schránky zůstane beze změny.

### 2. Konverzační vlákna jako v moderním e-mailovém klientu

- Doplnit ukládání a indexy pro `In-Reply-To` a `References`, normalizaci Message-ID a samostatnou identitu konverzace. Pro starší zprávy připravit omezené doplnění hlaviček ze schránky, pokud jsou ještě dostupné. Zprávy bez dostatečných vodítek ponechat samostatně; shodný předmět nebo kontakt sám o sobě není důvodem ke sloučení.
- Přehled zobrazí jeden řádek na vlákno: účastníky, předmět, poslední aktivitu, náhled, počet zpráv a nepřečtených. Uvnitř bude chronologická konverzace obou směrů s rozbalováním zpráv a načtením textu na vyžádání, možností přejít na první nepřečtenou a rozbalit dřívější zprávy. Opakované citace lze vizuálně sbalit, ale musí zůstat dostupné v plném uloženém textu. Zachovat escapovaný prostý text a zamezit načítání vzdálených obrázků.
- Umožnit opravu chybného seskupení rozdělením nebo sloučením vláken. Ošetřit chybějící rodiče, pozdě došlé zprávy, přeposlání, chybné cykly a kolize Message-ID. Seskupení konverzace nesmí zaměnit ani zahodit obsah odlišných zpráv.
- Přiřazení k rezervaci zůstává na jednotlivých zprávách. Vlákno může obsahovat více pobytů a bude to jasně označené; sloučení vláken nebo nová odpověď nepřepíše ruční rozhodnutí ani irelevanci. Případné hromadné přiřazení nabídnout po náhledu s výběrem zpráv. Rozbalení vlákna samo neoznačí nepřečtené skryté zprávy za přečtené; explicitní označení celého vlákna je samostatná akce podle pravidel první etapy.
- Stránkovat vlákna i delší konverzace v databázi, souhrny načítat hromadně a ověřit konstantní počet dotazů na stránku. Odpovědi se v této etapě dál odesílají z e-mailového klientu.

**Podmínka dokončení:** běžné školní vlákno vidím jako jednu přehlednou konverzaci, rozliším příchozí zprávy a odpovědi, otevřu starší text i citace a vidím nepřečtené. Stejný předmět jiné školy či nového pobytu se nesloučí bez spolehlivého vodítka. Ruční oprava seskupení zachová zprávy, přečtení i jejich přiřazení.

### 3. Stav vyřízení a připomenutí komunikace

- U vlákna zavést stavy **Čeká na naši odpověď / Čekáme na hosta / Vyřízeno** s přehledem a filtrem práce. Stav vyřízení je nezávislý na přečtenosti: přečtený dotaz může stále čekat na odpověď. Výchozí stav je sdílený obsluhou, bez předpokladu individuálních účtů za společným PINem.
- Dodat ruční změnu stavu a explicitní pravidla pro nové příchozí zprávy, odpovědi a znovuotevření vyřízeného vlákna. Irelevantní zprávy nesmí samy vytvářet práci. Samotné vytvoření konceptu nebo zařazení do fronty neznamená, že byla odpověď odeslána.
- Přidat **Připomenout později** s datem/časem v Europe/Prague, možností změnit či zrušit připomenutí a návratem vlákna do pozornosti v administraci. Opakování úlohy nebo restart aplikace nesmí vytvářet duplicitní připomenutí. Pravidlo pro novou odpověď během odložení stanovit při návrhu UI.
- Souhrn čekajících vláken a připomenutí zobrazit na přehledu, hromadně bez N+1. U změn uchovat čas a původ rozhodnutí v rozsahu dostupné autentizace; nepředstírat identitu konkrétního pracovníka, kterou admin PIN neposkytuje.

**Podmínka dokončení:** rozliším přečtenou poštu od vyřízené práce, najdu konverzace čekající na naši reakci nebo hosta a odložené vlákno se v určený čas vrátí do přehledu. Změny stavu a opakování úloh nezmění přiřazení k rezervaci ani irelevanci.

### 4. Rychlá ruční odpověď a šablony

- U zprávy i vlákna přidat **Odpovědět**. Otevře editovatelný koncept se zobrazenými příjemci, předmětem, tělem a podpisem. Příjemce odvodit ze zvolené zprávy a validního Reply-To, nikoli odhadovat z citací. Odpověď všem bude explicitní volba; To/Cc jsou viditelné a opravitelné před odesláním. From musí být ověřená nakonfigurovaná identita.
- Nabídnout šablony pro potvrzení příjezdu, žádost o počty hostů, stravování a doplnění kontaktu. Používat ověřené údaje rezervace, upozornit na nedoplněné proměnné a umožnit úpravy. Koncept uchovat při zavření či přerušení spojení; zahození konceptu je samostatná akce. Ruční odpověď i šablony fungují bez AI.
- Po kontrole uživatel výslovně klikne na **Odeslat**. Zmrazit přesnou verzi textu a příjemců do trvalého outboxu a předat ji Obanu. Uchovat stav koncept/fronta/odesílání/přijato poskytovatelem/chyba/nejasný výsledek; přijetí poskytovatelem nezaměňovat za doručení. Pozdější úprava konceptu nesmí změnit obsah už zařazeného odeslání.
- Zachovat Message-ID, In-Reply-To a References, aby odpověď patřila do stejného vlákna v Cozy Checkoutu i eM Clientu. Propojit místní odeslanou zprávu s pozdějším IMAP výskytem a zachovat přiřazení k rezervaci; nové odesílání nesmí změnit historické záznamy stávající GuestEmails rozesílky.
- Zvolený transport je SMTP stejné schránky; kopii ukládá samostatný IMAP APPEND z #184. Izolovaný účet není podmínkou implementace. Zachovat ověřenou identitu, TLS, Message-ID/References a nezávislé zotavení uložení kopie bez nového SMTP odeslání; provozní ověření provádí zadavatel podle MAILBOX_SYNC.md.
- Dvojklik, retry a souběh pracovníků nesmí odeslat tentýž outbox znovu. Použít stabilní identitu odeslání a idempotenci poskytovatele, pokud ji podporuje. Při timeoutu po možném přijetí zprávy, zejména u SMTP, zobrazit nejasný výsledek a ověřit jej před dalším pokusem; neposílat automaticky duplicitní odpověď. Chyby řešit bez zveřejnění hesel, textu zprávy nebo plných serverových odpovědí.
- Zachovat admin PIN, bezpečné vykreslení a validaci adres/hlaviček. Odesílání testovat falešným adaptérem (HTTP přes Req.Test), včetně chyb, nejistého výsledku, opakování, restartu a souběžného importu kopie. Produkční odeslání není součástí vývojových testů.

**Podmínka dokončení:** ručně nebo ze šablony upravím odpověď, zkontroluji adresáty a jedním kliknutím na **Odeslat**, bez dalšího dialogu, ji odešlu. Vidím skutečný stav pokusu, odpověď zůstane ve správném vlákně a zvolená cesta zajistí dohledatelnou kopii v Odeslané poště bez duplikace. Koncept, chyba nebo nejasný výsledek se nevydávají za doručenou odpověď.

### 5. AI návrh odpovědi přes OpenAI API

- Přidat **Navrhnout odpověď** nad konceptem. Uživatel může zadat záměr, například „Potvrď příjezd v 10 hodin, počet dětí ještě potřebujeme.“ Model dostane vybraný výřez konverzace a potřebné potvrzené údaje rezervace; vrátí upravitelný text konceptu a upozornění na nejasnosti.
- AI sama nevybírá adresáty ani neodesílá. Uživatel text opraví a po kontrole použije stejnou explicitní akci Odeslat z etapy 4. Generování nesmí přepsat mezitím provedené ruční úpravy; novou verzi nabídnout jako návrh. U konceptu rozlišit AI návrh od upravené verze a zaznamenat původ v přiměřeném rozsahu.
- Dostupnost, cenu a změny pobytu AI používá pouze z ověřených podkladů; samotný záměr obsluhy není důkazem dostupnosti nebo oprávněním k nepodloženému slibu. Chybějící údaje nevymýšlí a nové sliby nevydává za potvrzenou dohodu. E-mail a citace zůstávají nedůvěryhodný vstup; model nemá nástroje pro změnu rezervace, účetních dat ani odesílání pošty.
- Před zapnutím určit rozsah osobních údajů posílaných do API, konfiguraci/model a limity velikosti/ceny. Přílohy a nepotřebné údaje vynechat. Timeout, odmítnutí, neplatný výstup či výpadek modelu zachová ruční koncept a běžné odesílání. Ověřit přes Req.Test také podvržené instrukce, rozporné termíny a nepodložené sliby; vývojové testy nevolají reálný model ani neodesílají zprávy.

**Podmínka dokončení:** ze zprávy či vlákna a krátkého záměru vznikne editovatelná odpověď; po mých úpravách se odešle jen přes můj výslovný souhlas a se správnými adresáty. Selhání AI nezničí koncept a neblokuje ruční cestu.

### 6. Založení rezervace ze zprávy nebo vlákna, volitelně s AI

**Stav:** ruční část **6a je sloučená v #187**. Z této etapy zbývá pouze volitelná
**6b — AI předvyplnění**, s postupem v části **Nejbližší krok** výše.

- Přidat akci **Vytvořit rezervaci** u zprávy i konverzace. Otevře existující rezervační formulář s editovatelným předvyplněním a odkazy na zdrojové zprávy. Nabídnout výběr existujícího hosta/kontaktu a upozornit na možné existující rezervace; samotná shoda domény neznamená totožnost hosta.
- Nejprve dodat ruční cestu, která funguje bez AI. Volitelná AI extrakce navrhne kontakt, termín, počty hostů, stravování a poznámky z vybraných zpráv. Každý odvozený údaj doplní zdrojem/citací a označí nejistotu či rozpory; chybějící rok, počty nebo dohodu o termínu nesmí vydávat za potvrzené údaje. Odlišit aktuální dohodu od starších citací, návrhů a zrušených variant.
- Uživatel údaje zkontroluje a rezervaci výslovně uloží. Použít stávající kontexty, validace termínu/dostupnosti a oprávnění. Opakované kliknutí, retry či obnovení stránky nesmí založit duplicitního hosta nebo rezervaci. Původ zpráv uchovat pro dohledání; vytvoření rezervace a potvrzené přiřazení vybraných zpráv provést atomicky.
- Z celého vlákna přiřadit pouze zprávy, které uživatel vybere. U zpráv již přiřazených jinam nebo označených jako irelevantní ukázat konflikt a vyžádat explicitní ruční rozhodnutí; žádné tiché přesuny. Připravený formulář lze zavřít bez vytvoření rezervace a bez změn vazeb.
- AI pouze navrhuje hodnoty, nemá akce pro ukládání rezervací, odesílání pošty ani účetní operace. E-mail zůstává nedůvěryhodný vstup. Před zapnutím určit rozsah údajů posílaných do API a vynechat přílohy a nepotřebné osobní údaje. Model testovat přes `Req.Test`, včetně chyb, rozporných údajů a podvržených instrukcí. Při výpadku zůstává dostupný běžný ruční formulář.

**Podmínka dokončení:** ze zprávy i delšího vlákna založím po kontrole jednu rezervaci, dohledám podklady a vybrané zprávy se správně přiřadí. Zrušení formuláře nic nezmění; opakování nevytvoří duplicitu a chyba AI neblokuje ruční založení. Existující rezervace, vazby a finanční dokumenty se samovolně nemění.

### 7. Přehled dohod a otevřených otázek

- Nabídnout souhrn vlákna či komunikace rezervace na vyžádání: potvrzené dohody, nové návrhy a to, co ještě chybí nebo čeká na odpověď. Každý závěr odkázat na konkrétní zprávu; při více pobytech jasně oddělit, ke kterému se vztahuje.
- Nová zpráva, oprava přiřazení nebo změna relevantních podkladů označí uložený souhrn za neaktuální. Ukázat čas a rozsah zdrojů; originální zprávy zůstávají dostupné. Omezení údajů, citace, chování při výpadku a testy navazují na společná pravidla OpenAI výše.

**Podmínka dokončení:** z dlouhé konverzace rychle zjistím, co je dohodnuté a co chybí, a každý bod ověřím ve zdrojové zprávě. Zastaralý souhrn je zřetelně označený.

### 8. Návrh změny existující rezervace ze zprávy

- Z vybrané zprávy nebo vlákna nabídnout porovnání navržených údajů se současnou rezervací, například změnu počtu dětí, termínu či stravování. U každé změny uvést původ, původní hodnotu, novou hodnotu a případnou nejistotu; uživatel rozhodne po jednotlivých položkách.
- Před uložením znovu ověřit aktuální stav rezervace, souběžné úpravy a stávající validace. Změna musí projít existujícími kontexty a finančními pravidly: nevystavovat ani nepřepisovat doklady automaticky a neměnit historické cenové snapshoty. Samotná zpráva ani AI nezpůsobí zápis.

**Podmínka dokončení:** vidím konkrétní rozdíly a zdroje, potvrdím vybrané změny a uložení respektuje aktuální validace i souběh. Odmítnutí návrhu nic nezmění a účetní dokumenty zůstávají nedotčené.

## Rozhodnutí

| Datum | Rozhodnutí a důvod | Zdroj |
| --- | --- | --- |
| 2026-12-02 | První dodávka má umožnit prohlížení pošty u rezervace. Souhrny a pokročilé návrhy lze dodat po ověření dat. | Zadání |
| 2026-12-02 | Pilot načítá omezenou historii jedné schránky. Ruční oprava je dostupná od prvního dne. | Návrh k realizaci |
| 2026-12-02 | Text korespondence je přístupný v administraci. První verze pracuje s originálem příloh ve schránce. | Návrh k realizaci |
| 2026-12-02 | Původní pořadí navazujících dodávek: odkazy/rychlá synchronizace/nepřečtené, konverzační vlákna, vytvoření rezervace ze zprávy nebo vlákna s volitelnou AI. | Navazující zadání |

Při doplnění odpovědního workflow je doporučené pořadí: vstupy/nepřečtené → vlákna → stav vyřízení → ruční odpovědi/šablony → AI návrh odpovědi. Založení rezervace lze dodat samostatně po vláknech; souhrny a návrhy změn navazují podle provozní potřeby.

## Provozní ověření oddělené od dalšího vývoje

- Merge #187 je ověřený; z něj nelze odvodit nasazení, aplikování migrací nebo výsledek CI.
  Zadavatel ověří CI. Poslední zaznamenané lokální ověření #187 je **112 cílených testů**,
  nikoli celá aplikační ani browser sada.
- Před nasazením #187 aplikovat `20261203050000_add_mail_booking_creations.exs`
  a `20261204010000_add_mail_deletions.exs`; nová fronta `mailbox_deletions` je v konfiguraci.
  Postupy a nevratnost smazání jsou v [MAILBOX_SYNC.md](../integrations/MAILBOX_SYNC.md).
- SMTP zadavatel ověřil. Tento plán nemá zaznamenané závěrečné ostré ověření APPEND,
  nového UID mazání ani kvality AI návrhů; nepotvrzovat je jen podle testovacích adaptérů.
  Podpora UIDPLUS/IMAP4rev2 a oprávnění k mazání se ověří na nepotřebné zprávě.
- Dořešit retenční a zálohovací politiku; ruční odstranění spamu není automatická retence.
  Práce na 6b nevyžaduje izolovaný účet ani skutečné odesílání/mazání ve vývoji.

## Postup realizace — aktuální checklist

- [x] Etapa 1: vstupy, IMAP/Oban import, nepřečtenost a rychlá synchronizace.
- [x] Etapa 2: konverzační vlákna, čtení a ruční opravy seskupení.
- [x] Etapa 3: vyřízení a připomenutí.
- [x] Etapa 4: sdílené koncepty, šablony, SMTP, neměnný outbox a kopie Odeslané pošty.
- [x] Etapa 5: AI návrh odpovědi, záměr a převzetí chráněné verzí konceptu (#185).
- [x] Kontakty, označení konceptů a samostatný nový e-mail (#186).
- [x] Etapa 6a: ruční založení rezervace ze zpráv, výběr zdrojů, odložený host a atomické idempotentní uložení (#187).
- [x] Doplňky #187: odesílání bez dialogu, kontrola předmětu, výslovné místní/serverové mazání, potlačení reimportu a přehled irelevantní pošty.
- [ ] **Etapa 6b: AI předvyplnění nové rezervace s citacemi a výslovným převzetím — další implementace.**
- [ ] Etapa 7: souhrn dohod a otevřených otázek s citacemi a označením neaktuálnosti.
- [ ] Etapa 8: porovnání a ruční potvrzení návrhů změn existující rezervace.

Automatické přiřazování není zbývající úkol: platí pouze ručně potvrzované návrhy.
Provozní ověření z předchozí části není označeno jako dokončené samotnou implementací.

## Předání agentovi v novém vlákně

- Začít načtením aktuálního main podle AGENTS.md. Ověřený základ tohoto předání je
  `01556e1` po merge #187; #187 se už neopravuje jako otevřená větev. Novou etapu
  založit samostatně z čerstvého main, případné opravy hotové pošty jasně oddělit.
- Přečíst aktuální souhrn, **Nejbližší krok: etapa 6b**, checklist a
  MAILBOX_SYNC.md; historii níže používat jako záznam dřívějších rozhodnutí a testů,
  nikoli jako seznam stále otevřených etap. Bez další změny priority navázat 6b.
- Relevantní kód: `lib/cozy_checkout/correspondence/booking_creations.ex`,
  `reply_ai.ex`, `reply_suggestions.ex`, `deletions.ex` a
  `lib/cozy_checkout_web/live/{mail_booking_live,mail_booking_sources_component}.ex`,
  `booking_live/form_component.ex`, `booking_live/guest_form_component.ex`.
  Zkontrolovat jejich kontextové a LiveView testy před návrhem řešení.
- Zachovat ruční rozhodnutí a hranice vláken, lokální nepřečtenost, PIN, neměnný
  outbox, nezávislé APPEND a mazání, technické otisky proti reimportu, atomické
  uložení 6a a existující finanční pravidla. AI není nová cesta k automatickému zápisu.
- Před 6b upřesnit data/model/limity a nechat schválit konkrétní řešení N+1.
  Testy externího API připravit přes Req.Test. Dodržet aktuální pravidla AGENTS.md
  pro spouštění testů a formatter; CI nepollovat, výsledek ověří zadavatel.

## Ověření a podmínky dokončení MVP

- Na známém školním pobytu sjednotit příchozí zprávu, odpověď z eM Clientu a další reakci. V detailu rezervace lze bez otevření eM Clientu přečíst jejich obsah a pořadí ověřit proti schránce.
- Ověřit stejný kontakt u dvou rezervací, nový ročník ve starém vlákně, vlastní školní doménu, veřejnou doménu, zprávu bez Message-ID, přeposlání a opravu chybné shody. Opakovaný import nesmí přepsat ruční rozhodnutí.
- Testovat přerušení před uložením kurzoru, opakování dávky, změnu UIDVALIDITY, kopii v druhé složce, kolizi Message-ID a poškozenou zprávu. Pokrýt malým počtem testů i chování se skutečně delší historií a ověřit, že počet databázových dotazů na stránku neroste s počtem položek.
- Testovat český a polský text, HTML-only zprávu, externí obrázek a přílohu. Ověřit nedostupnost obsahu i endpointů nepřihlášenému uživateli a zachování stavů stávající rozesílky.
- Použít testovací IMAP adaptér nebo izolovanou testovací schránku. Případná HTTP volání na model testovat přes Req.Test.

## Nasazení a předání

Nasadit aditivní databázovou migraci, zapnout funkci konfigurací a nejdřív importovat krátký rozsah. Provozní log obsahuje čas, složku, počty a kategorii chyby, bez textu zpráv a přihlašovacích údajů. Produkční kopie zpráv zahrnout do pravidel přístupu k zálohám a uchování. Vypnutím synchronizace lze zastavit další čtení schránky. Import sám nemění rezervace, účetní data ani stav e-mailů ve schránce.

## Historie implementace a ověření

Následující záznamy jsou chronologické. Formulace „zbývá“, tehdejší větve,
počty testů a starší návrhy platí k datu daného záznamu. Aktuální rozsah a další
krok určují souhrn, checklist a předání výše; historické požadavky na izolovaný
účet, další potvrzovací dialog nebo automatické přiřazování je nenahrazují.

### Průběh první etapy a předání (2026-12-02)

- Větev vychází z `origin/main` na `72da97498f63b6c0e793b147b05769abb724bfd9`. Plán převzat přímo z PR #173, protože v hlavní větvi ještě nebyl.
- Migrace `20261202160000_create_correspondence.exs` aditivně vytváří `correspondence_messages` a `correspondence_assignments` s UUID, časovými značkami, FK, indexy a unikátním přiřazením podle zprávy. Obsah a strukturované adresy jsou oddělené od ručního rozhodnutí; odpojení zachovává rozhodnutí s prázdným `booking_id`. Další ruční oprava aktualizuje poslední rozhodnutí, nejde o úplný audit všech historických změn.
- Kontext `CozyCheckout.Correspondence` poskytuje uložení lokální zprávy, stránkování po 20 položkách stabilně podle času a ID, načtení textu a ruční opravu přiřazení. Výpis jedním SQL dotazem nevybírá tělo zprávy; místní čas počítá PostgreSQL pro `Europe/Prague`. Otevření textu používá samostatný dotaz omezený na danou rezervaci. Tento postup proti N+1 schválil zadavatel.
- Detail rezervace obsahuje korespondenci v sekci Komunikace, původní historii odesílání a stavy zachovává odděleně. `/admin/correspondence` nabízí nepřiřazené zprávy a hledání podle adresy, předmětu a data `RRRR-MM-DD`. Rezervace se hledají podle jména či termínu s limitem 30 výsledků. Přesun i odpojení jsou dostupné u jednotlivé zprávy.
- K novému přiřazení jsou povolené jen nesmazané rezervace ve stavu `upcoming` a `active` s nesmazaným hostem. Dokončené (uzavřené), zrušené a smazané rezervace nejsou kandidáty; omezení kontroluje také kontext při zápisu. Dříve přiřazená korespondence zůstává čitelná i po dokončení rezervace.
- Text se vykresluje jako escapovaný prostý text; přílohy pouze jako informace. Obě stránky chrání existující admin PIN v routeru i při LiveView mountu. V první etapě se zprávy neodesílaly ani nenačítaly ze schránky; následující rozšíření stejného PR přidává IMAP čtení.
- Testovací data vznikají výhradně v SQL sandboxu testu `test/cozy_checkout_web/correspondence_live_test.exs` přes `create_message/1`; nejsou produkčním seedem. Test pokrývá přečtení obou směrů, přesun do druhé rezervace, odpojení a opětovné přiřazení, HTML escapování, odmítnutí nepovolených rezervací a přístupu bez PINu, stránkování a konstantní počet SQL dotazů pro 1 a 22 zpráv.
- Ověření: lokálně prošlo všech 10 testů v `correspondence_live_test.exs` a `guest_email_live_test.exs` na izolovaném PostgreSQL 17 (včetně aplikace migrací na čisté databázi). Použit Elixir 1.20.4 / OTP 29 dle `.tool-versions`. Prošla také projektová kontrola `MIX_ENV=test mix format --check-formatted` a `git diff --check`. Celou testovací sadu ponecháváme GitHub CI; její výsledek ověří zadavatel.
- Není třeba nová konfigurace ani přístup k produkční schránce. Před nasazením spustit migraci. Toto platilo pro první commit; IMAP konfiguraci a další migraci doplňuje pokračování níže. Automatické párování zůstává navazující etapou.

### Pokračování ve stejném PR #174 (2026-12-02)

- Na žádost zadavatele doplněno IMAP čtení a Oban synchronizace do stejné větve. Aktuální `origin/main` zkontrolován, bez nových commitů proti základu.
- Migrace `20261202170000_add_mailbox_sync.exs` přidává obsahový otisk a Message-ID k lokální zprávě, tabulky schránek/složek s kurzorem a zdrojové výskyty s unikátním klíčem složka/UIDVALIDITY/UID. Výskyty obsahují odkaz na zprávu nebo kategorii chyby bez obsahu. Změny jsou aditivní; původní ruční data a přiřazení zachováváme.
- Čtecí IMAP adaptér nad OTP SSL používá implicitní TLS s ověřením certifikátu a hostitele, `EXAMINE`, `UID SEARCH`, `UID FETCH RFC822.SIZE INTERNALDATE` a `BODY.PEEK[]`. Neprovádí `SELECT`, `STORE`, přesuny, mazání ani zápis příznaků. Podporuje LOGIN přes TLS; STARTTLS a OAuth nikoli. Ne-ASCII názvy složek se konfigurují serverovým názvem v modified UTF-7.
- Povinné pevné `MAILBOX_IMPORT_SINCE` nastavuje počátek historie podle serverového INTERNALDATE. Bez něj a úplné konfigurace se nic nenačítá. Změna data nebo UIDVALIDITY znovu projde povolený rozsah, s deduplikací. Rozsah není automaticky odvozen od dnešního dne ani od nejbližší rezervace.
- Jedna dávka načítá nejvýše 20 zpráv do 2 MB, prohledává nejvýše 500 UID, úloha má limit 2 minuty. Cron každých 5 minut i ruční spuštění plánují stejné úlohy pro jednotlivé složky; oddělený plánovač nezablokuje druhou složku kvůli retry první. Obsah, výskyty a kurzor jsou ve stejné transakci; databázový advisory lock serializuje stejnou složku napříč uzly. Výpadek před commitem neposune kurzor.
- Deduplikace porovnává otisk dekódovaných stabilních hlaviček, struktury i obsahu včetně příloh. Různý obsah se stejným Message-ID se nezahodí. Kopie v jiné složce nebo nové UIDVALIDITY využije původní místní zprávu; směr zachovává první výskyt. Synchronizace nevytváří ani nemění přiřazení k rezervaci, takže zachovává ruční přesun i odpojení.
- MIME zpracovává `mail` 0.5.2, charset `codepagex` 0.3.0 s vlastním backendem ISO-8859-1/2 a Windows-1250/1252 a HTML entity `html_entities`. Preferuje text/plain, HTML se převádí na inertní prostý text. Originál ani přílohy se neukládají. Poškozené, nepodporované nebo příliš velké zprávy neblokují další UID; mají samostatnou možnost opakovaného načtení.
- Admin přehled zobrazuje počátek historie, průběh, poslední úspěšnou dávku a nejvýše 30 posledních chyb. Původní stavový přehled načítal dva hromadné dotazy; průběžný přehled níže přidává hromadný dotaz na stavy úloh, stále bez N+1. Časová osa zachovává dříve schválený dotaz bez těl zpráv. PIN chrání také nové akce.
- Ověření: **24 cílených testů prošlo** v souborech `correspondence_sync_test.exs`, `correspondence_imap_test.exs`, `correspondence_live_test.exs` a `guest_email_live_test.exs`. Pokrytý je import obou složek a čtení v rezervaci, opakování a kopie, kolize/chybějící Message-ID, UIDVALIDITY, rollback uprostřed dávky, obnovení po síťové chybě, ruční odpojení, chyby MIME, limity, český/polský text i Windows-1250, HTML a přílohy, čtecí IMAP příkazy a nastavení TLS. Testovací PostgreSQL 17 zůstává izolovaný. Skutečné spojení s poskytovatelem nebylo provedeno; transportový test kontroluje nastavení TLS a protokol, nikoli síťový handshake.
- Kontroly `MIX_ENV=test mix compile --warnings-as-errors`, `MIX_ENV=test mix format --check-formatted` a `git diff --check` prošly na připnutém toolchainu.
- Provozní konfigurace, obnova a vypnutí jsou v [MAILBOX_SYNC.md](../integrations/MAILBOX_SYNC.md). Produkční schránka ani reálné odesílání nebyly použity. Celou sadu ponecháváme GitHub CI; výsledek ověří zadavatel.

Následuje pilot na skutečné izolované IMAP schránce a ověření názvů složek eM Clientu. Poté konzervativní párovací pravidla s odděleným časovým oknem vůči datu zprávy a ochranou ručních rozhodnutí. Konkrétní počátek produkční historie a retenční politiku potvrdíme před zapnutím. Souhrny a návrhy přes OpenAI API zůstávají další etapou.


### Diagnostika po prvním pokusu o připojení (2026-12-02)

Po hlášení obecné chyby doplněny bezpečné kategorie připojení, TLS, přihlášení,
otevření složky a importu. Kategorie a ID složky jsou přímo v textu logu i při
produkčním formátu bez metadat; administrace zobrazuje uloženou kategorii. U výjimek
se loguje jen třída a místo v aplikačním kódu, nikoli zpráva či argumenty. Přidány
regresní testy odmítnutého přihlášení/složky a redakce neznámých detailů. Lokálně
prošlo 22 cílených testů synchronizace, IMAP a LiveView; bez produkčních přihlašovacích
údajů nelze z původního obecného logu určit skutečnou příčinu nasazeného importu.
Nejde o změnu databáze ani konfigurace; po nasazení lze podle nové kategorie
pokračovat v diagnostice. Nové dotazy ani N+1 nevznikají.


### Viditelný průběh synchronizace (2026-12-02)

Po úspěšném nastavení přihlášení zadavatel postrádal informaci, zda se stále
stahuje. Přehled proto ukazuje pro obě nakonfigurované složky čekání na první
import, frontu, běžící stahování, opakování po chybě, selhání nebo dokončení.
Stav vychází z úloh Obanu, včetně úloh ještě před vytvořením lokální složky;
nezavádíme trvalý příznak „běží“, který by po pádu mohl zůstat viset.

Každé 3 sekundy se hromadně obnoví stav a počty jedinečných zpráv a chybných
výskytů. Po úspěšné dávce se aktualizuje také seznam zpráv, se zachováním hledání
a otevřeného textu. Počty jsou potvrzené uložené výsledky, nikoli odhad zbývajícího
objemu. Celkový počet zpráv není známý, proto UI neslibuje procenta dokončení.

Nevzniká nová migrace ani env proměnná. Stav používá pevné tři SQL dotazy včetně
skupinových počtů a stavů úloh, bez N+1. Kontextové testy ověřují stejný počet
dotazů pro 1 a 21 importovaných zpráv. Lokálně prošlo 18 cílených testů kontextu
a LiveView, včetně změn stavů, automatického obnovení obsahu a zachování hledání
i otevřené zprávy. Celou sadu ponecháváme GitHub CI; výsledek ověří zadavatel.


### Nulový počet při průchodu historie (2026-12-02)

Po hlášení běžícího importu s nulovým počtem nalezen problém pomalého průchodu
prázdných nebo starých rozsahů UID. Jedna úloha nyní přeskočí až 20 prázdných
oken po 500 UID namísto jediného okna; po nalezení shody zachovává omezení 20
zpráv a 2 MB. Žádné tělo vyloučené datem se nečte. UI ukazuje vysvětlení a poslední
prohledané UID, úspěšné logy obsahují počet nalezených výskytů a kurzor přímo v textu.
Příčinu konkrétního nasazeného importu je ještě nutné rozlišit podle data importu,
chyb a pohybu času/kurzoru. Bez nové migrace nebo konfigurace, bez nových SQL dotazů.

Ověření této opravy: 25 cílených testů IMAP, synchronizace a LiveView prošlo,
včetně průchodu prázdné historie a pevného limitu 20 oken. Kompilace s kontrolou
varování, projektové formátování a whitespace prošly. Celou sadu ponecháváme CI.


### Kompatibilita MIME a rozlišení chyb (2026-12-02)

Po hlášení některých nedekódovatelných zpráv reprodukovány testem odmítnuté aliasy
CP1250/x-cp1250 a vadná hlavička Date v knihovně mail 0.5.2. Doplněny běžné aliasy
CP1250/1252 a latin1/latin2, fallback z vadného Date na validní INTERNALDATE a
přijetí zpráv bez viditelného To/Cc, bez vymýšlení příjemce. Platné zprávy zachovávají
původní obsahové otisky, aby nevznikly duplikáty při opakovaném importu.

Kontext nyní uchovává bezpečné kategorie unsupported_charset / invalid_encoding /
invalid_headers / invalid_mime a UI je vysvětluje. Po nasazení je nutné staré chyby
zkusit načíst znovu; z původní obecné chyby příčinu konkrétního UID nezjistíme.
Zadavatel nemohl identifikovat odesílatele, protože chybový přehled ukazuje pouze
UID. Příčinu jeho jednotlivých zpráv proto nepovažujeme za potvrzenou. Žádná nová
migrace ani konfigurace, žádné nové SQL dotazy nebo N+1. Oficiální zdroj mail 0.5.2
ověřen pro parsování data a charset handler; produkční schránka nebyla použita.

Ověření opravy: před změnou nové reprodukční testy selhaly; po změně prošlo všech
30 cílených testů MIME, IMAP, synchronizace a LiveView. Prošla kompilace s kontrolou
varování, projektové formátování i whitespace. Celou sadu ponecháváme GitHub CI;
výsledek ověří zadavatel.


### Náhradní dekódování chybných UTF-8 sekvencí (2026-12-02)

Po hlášení kategorie invalid_encoding doplněn druhý dekódovací pokus: pouze po
selhání striktního kódování nahradí neplatné bajty znakem � a zachová platné UTF-8
části. Nehádá Windows/ISO znakovou sadu a neobchází jiné chyby MIME. Uživatel vidí
upozornění a může ověřit přesné znění v originálu. Malá aditivní migrace
20261202180000_add_correspondence_encoding_repaired.exs přidává encoding_repaired,
včetně false pro stávající zprávy. Žádné nové env proměnné ani SQL dotazy/N+1.

Otisk opraveného obsahu zahrnuje původní neplatné bajty ve stabilních hlavičkách a
těle, aby náhrada různých bajtů nesloučila odlišné zprávy. Transportní hlavičky do
něj nevstupují. Otisky dříve platných zpráv se nemění. Chybné výskyty lze načíst
znovu stávajícím tlačítkem; originál schránky ani uložená ruční rozhodnutí se nemění.

Lokálně prošlo 27 cílených testů MIME, synchronizace a LiveView, včetně zachování
platných českých znaků kolem neplatných/neúplných bajtů, inertního HTML, viditelného
upozornění, idempotentního opakování a rozlišení různých poškozených obsahů. Nová
migrace byla aplikována na izolované testovací DB. Prošla kompilace, formátování a
whitespace; celou sadu ponecháváme CI. API :unicode.characters_to_binary ověřeno v
oficiální dokumentaci OTP; produkční schránka nebyla použita.

### Návrhy s ručním potvrzením a irelevance (2026-12-02)

Na souhlas zadavatele doplněny čerstvě počítané návrhy podle přesné e-mailové adresy
kontaktního hosta a data zprávy. Výchozí okno 180 dní před příjezdem až 30 dní po
odjezdu je konfigurovatelné MAILBOX_MATCH_DAYS_BEFORE/AFTER. Pražské datum zprávy
je nezávislé na dnešku a MAILBOX_IMPORT_SINCE. Směr určuje protistranu; vlastní
známé adresy se vylučují. Domény, podobný předmět a text zprávy nejsou vodítkem.

Návrhy zahrnují i dokončené pobyty s jasným označením; ruční vyhledávání zůstává
omezené na upcoming/active. Zrušené či smazané rezervace a smazaní hosté se vylučují.
Návrh nikdy sám nezaloží přiřazení; při potvrzení se znovu ověřuje dostupnost,
e-mail i okno. Ruční rozhodnutí mají přednost, včetně odpojení a odmítnutí návrhů.
Důvod potvrzení uchovává adresu a okno. Zámek zprávy brání přepsání mezitím provedené
ruční změny. Zdroj zůstává manual; nové automatické pravidlo tím nevzniká.

Zadavatel také požádal o možnost označit zprávu jako irelevantní. Tlačítko Nesouvisí
s rezervacemi ji skryje z nepřiřazených i hledání a zůstane respektováno při importu.
Obsah se nemaže, rezervace se touto akcí neodpojí. Přehled skrytých zpráv zatím není;
explicitní kontextové ruční přiřazení může příznak zrušit.

Přidané aditivní migrace: 20261202190000_index_correspondence_contact_email.exs
(index lower(btrim(email))) a 20261202200000_add_correspondence_irrelevance.exs
(příznak na rozhodnutí a constraint bránící současnému přiřazení a irelevanci).
Zadavatel výslovně schválil řešení N+1: jeden hromadný dotaz na kandidáty až 20
zpráv, s limitem 30 kandidátů na zprávu a plným počtem shod pro nejednoznačnost.
Zprávy ani těla se pro návrhy nedotazují jednotlivě. Ochrana administrace se nemění.

Ověření: 29 cílených testů návrhů, synchronizace a LiveView prošlo. Pokrytá je oběma
směry správná protistrana, přesná adresa, nejednoznačnost a limit výsledků, obě
hranice okna i pražská půlnoc, dokončené/zrušené/smazané pobyty, změna dat mezi
návrhem a potvrzením, ochrana ručního rozhodnutí, odmítnutí a irelevance včetně
nového otevření a opakovaného importu. Počet dotazů na návrhy je jeden pro 1 i 20
zpráv. Nové migrace ověřeny na izolované DB; celou sadu ponecháváme GitHub CI.

Následuje provozní ověření návrhů a zaznamenání chybných/nejasných shod. Teprve podle
výsledků povolit jednoznačná automatická pravidla, přidat odpovědní hlavičky a
ověřené kontakty/domény. OpenAI zůstává mimo tuto etapu.

Prošla také kompilace s kontrolou varování, projektové formátování a whitespace.
Výsledek celé GitHub CI sady ověří zadavatel.

### Zjednodušení kontroly návrhů (2026-12-02)

Na požadavek zadavatele přesunuty návrhy do samostatného kompaktního seznamu nad
ostatní poštu. Jediný pobyt se ukazuje přímo, více kandidátů má výběr s potvrzením
teprve po volbě. Akce jsou ikony ✓ a × s přístupnými popisky; důvod je v nápovědě
ⓘ. Předmět otevře skutečný text a ⋮ nabízí irelevanci. Odmítnutí vrací zprávu mezi
ostatní nepřiřazené; přiřazení a ochrana ručních rozhodnutí se nemění. Zprávy se
neduplikují v obou seznamech; jde o rozdělení aktuální stránky, nikoli nový globální
filtr. Žádné nové SQL dotazy, migrace či env proměnné.

Před pokračováním sloučen aktuální origin/main (c5c36b6, změny PR #175 a CI), bez
konfliktů s korespondencí. Prošlo 9 cílených LiveView testů, včetně volby při více
shodách, tooltipu, unikátních ID, čtení zprávy a ikonového potvrzení/odmítnutí.
Celou sadu ponecháváme GitHub CI; výsledek ověří zadavatel.


### Doménové návrhy pro neveřejné adresy (2026-12-02)

Na další výslovný požadavek zadavatele doménové návrhy nevyžadují předchozí ruční
ověření školní domény. Pokud se shoduje celá doména protistrany a kontaktního hosta
a nejde o známou veřejnou doménu, nabídne se slabší návrh s ručním potvrzením. Nejde
o povolení automatického párování ani o ověření vlastnictví školy. Zůstává okno
180/30 dní, omezení stavů a přednost ručních rozhodnutí i irelevance.

Zdrojem je MIT snapshot microlinkhq/free-email-domains (dříve Kikobeats), commit
975428090378f75be00c0643606d1c7f831d5762, 35 283 položek. Doplněny české běžné a
legacy schránky, veřejné domény HEY a Infomaniaku, zoznam.sk a rezervované příklady.
Celkem 35 300 domén. Primární zdroje Seznam/Economia/Tiscali/Infomaniak/HEY, licence,
digest a aktualizační postup jsou přiložené v priv/correspondence. Síť se nepoužívá
za běhu ani při migraci. Snapshot zůstává neměnný kvůli reprodukovatelnosti migrace.

Migrace 20261202210000_add_correspondence_domain_suggestions.exs přidává lookup s
UUID, unikátním indexem domény a časovými značkami, SQL normalizaci/klasifikaci a
index domény hosta. Normalizace přijímá běžné ASCII/punycode DNS názvy, odmítá
neplatné adresy, lokální hostitele a IP adresy. Veřejné subdomény se blokují,
organizační domény se porovnávají přesně bez slučování rodičů. Vlastní domény
aplikace se nepoužijí pro doménové návrhy; přesná adresa má stále přednost.

Typ shody vstupuje do pořadí, tooltipu a uloženého důvodu potvrzení. Kandidát se
při potvrzení znovu ověřuje i proti aktuální klasifikaci domén. Zachován schválený
jeden hromadný SQL dotaz, limity 20×30 a plný počet shod; žádné dotazy v cyklu UI
ani odesílání seznamu veřejných domén v každém požadavku. Žádné nové env proměnné.

Ověření: 21 cílených testů návrhů a LiveView prošlo. Pokrytá shoda obou směrů a
správné protistrany, priorita přesné adresy, veřejné české/globální/legacy domény,
subdomény a podobné adresy, vlastní doména, chybné adresy a IP, ruční potvrzení,
nová klasifikace mezi návrhem a potvrzením a jeden dotaz pro 1 i 20 doménových zpráv.
Migrace včetně down/up ověřena na izolované DB; produkční schránka nebyla použita.
Celou sadu ponecháváme GitHub CI; výsledek ověří zadavatel.

Prošla také kompilace s kontrolou varování, projektové formátování a whitespace.


### Doplnění dalších kroků do plánu (02.12. 2026)

Na požadavek zadavatele doplněny tři navazující etapy v požadovaném pořadí, včetně
podmínek dokončení: vstupy do pošty a nepřečtené, moderní konverzační vlákna a
vytvoření rezervace ze zprávy/vlákna s volitelnou AI. Před první etapou zůstává k
potvrzení význam přečtenosti (lokální společná administrace versus IMAP Seen)
a počáteční stav historického importu. Jde pouze o aktualizaci plánu; nové funkce,
migrace ani konfigurace se tímto commitem neimplementují. Lokální testy nebyly
spuštěny, protože se měnila jen dokumentace; výsledek CI ověří zadavatel.


### Rozšíření plánu o odpovědní workflow a nové předání (02.12. 2026)

Po sloučení PR #174 vytvořena nová dokumentační větev z aktuálního origin/main
eda993e. Na požadavek zadavatele doplněny rychlé odpovědi s koncepty, šablony,
AI návrh/upravení/výslovné odeslání, stavy vyřízení, připomenutí, souhrny dohod a
návrhy změn rezervací. Odesílání má nejprve ověřit transport a Odeslanou poštu,
vlákna a outbox včetně nejasného výsledku, aby retry nevytvářel duplicitní odpověď.
Přidáno samostatné předání pro nový chat s první implementační etapou a otevřenými
rozhodnutími. Nové funkce se tímto PR neimplementují; žádná migrace ani konfigurace.
Lokální testy nebyly spuštěny, protože jde pouze o dokumentaci. Kontrola projektového
formátování a whitespace prošla; výsledek CI ověří zadavatel.


### Etapa 1: vstupy, rychlá synchronizace a lokální nepřečtenost (02.12. 2026)

Implementační větev `feat/mail-unread-navigation` založena z čerstvého
`origin/main` (`eda993e`). Aktualizovaný plán včetně předání převzat z otevřeného
PR #176 (`f8b8b72`); dokumentační větev nebyla základem implementace.

Zadavatel před implementací výslovně schválil společný lokální stav obsluhy bez
změny IMAP příznaků, pevný okamžik aktivace pro historickou poštu a hromadné
počty bez N+1. Migrace `20261202220000_add_local_mail_read_state.exs` uloží okamžik
aktivace jednou v databázi, doplní příznak `unread`, serverový `mailbox_received_at`
a částečný index příchozí nepřečtené pošty. Existující zprávy zůstanou přečtené.
Při vložení nové logické zprávy databázový trigger porovná INTERNALDATE s aktivací;
pokud serverový čas chybí, použije datum zprávy. Novější příchozí jsou nepřečtené,
starší historie i odchozí pošta přečtené. Trigger se spouští jen při vložení,
nikoli při aktualizaci; deduplikace nepřepisuje existující řádky. Rozšíření historie,
kopie, opakování, přesun ani nová UIDVALIDITY tedy přečtenost neobnoví. Žádné nové
env proměnné; migraci spustit před novou verzí aplikace.

Seznam rezervací má u pobytu přímý odkaz do rozbalené Komunikace, odznak počtu
nepřečtených a zachovává filtry pro návrat. Hlavní přehled i seznam rezervací
nabízejí celou poštu, globální nepřečtené s filtrem a samostatné nepřiřazené.
Přehled korespondence rozlišuje celou poštu a nepřiřazené a umožňuje zapnout filtr
nepřečtených; hledání a stránkování probíhá v SQL. Text se stále načítá na vyžádání.
Až jeho zpřístupnění označí příchozí zprávu za přečtenou; u obou zobrazení zpráv
jsou i explicitní akce přečtené/nepřečtené. Otevření samotné rezervace či seznamu
přečtenost nemění. Rozbalený text zůstává dostupný i po přečtení ve filtru
nepřečtených do dalšího obnovení seznamu.

Rychlá synchronizace používá existující unikátní Oban úlohy pro povolené složky
účtu. Sdílený přehled obnovuje každé 3 sekundy stav fronty/běhu/chyby, čas poslední
úspěšné dávky a odznaky bez reloadu. Změna přečtenosti obnoví počty aktuálního
přehledu ihned; ostatní otevřené přehledy je převezmou při dalším tiku.

Počty rezervací tvoří jeden GROUP BY dotaz omezený na ID zobrazených rezervací;
globální nepřečtené a nepřiřazené jeden agregační dotaz nad celým přehledem.
Nepřečtené počítají jen logické příchozí zprávy bez irelevance, nepřipojují tabulku
výskytů a nezávisí na stránce. Stav synchronizace dál používá stávající tři hromadné
dotazy. Nedochází k dotazům pro jednotlivé řádky. Explicitní změna přečtenosti
ověřuje aktuální rozsah pod stejným zámkem zprávy jako ruční přiřazení.

Ověření na izolovaném PostgreSQL 17 a testovacím IMAP adaptéru: **58 cílených testů
prošlo** (korespondence LiveView, synchronizace, čtecí IMAP transport, návrhy,
hlavní přehled, hledání rezervací a rozesílka hostům). Zahrnuje přímé odkazy,
rozbalení a návrat, globální a rezervační počty, konstantní počet dotazů, explicitní
přečtení/nepřečtení, přesun, odpojení, irelevanci, historický cutoff podle
INTERNALDATE, kopie a UIDVALIDITY, unikátní rychlou synchronizaci z obou přehledů
a PIN včetně nové filtrované cesty. Produkční schránka ani reálné odesílání nebyly
použity. Celou sadu a výsledek GitHub CI ověří zadavatel; na CI se nečeká.

Migrace ověřena také down/up na izolované DB a na zprávě vložené před jejím
spuštěním: obsah se zachoval a dosavadní zpráva byla přečtená i s budoucím datem.
Prošla kompilace s kontrolou varování, projektové formátování a whitespace na
Elixiru 1.20.4 / OTP 29.1 podle `.tool-versions`.

Předání další etapě: zachovat lokální přečtenost na jednotlivých zprávách, pevnou
aktivaci a ochranu ručních rozhodnutí i irelevance. Vlákna, odpovědi, AI a založení
rezervace nejsou součástí této dodávky. Ověření na skutečné izolované schránce
zůstává provozním pilotem podle MAILBOX_SYNC.md.


### Etapa 2: konverzační vlákna (02.12. 2026)

Po pokynu pokračovat podle plánu připravena samostatná větev
`feat/mail-conversation-threads`. Načten aktuální origin/main (`eda993e`), větev
založena z main a navázána na implementaci první etapy (`3bea758`, otevřené #177).
PR bylo původně založeno nad větví #177. Po sloučení #177 rebazováno na aktuální
main (`807c058`) a základ PR #178 přesměrován přímo na main.

Zadavatel před implementací schválil hromadné dotazy: jeden stránkovaný agregovaný
SQL dotaz na přehled vláken, jeden na metadata otevřené stránky konverzace, tělo
samostatně na vyžádání a nadále jeden hromadný dotaz na návrhy přiřazení.
Stávající globální/rezervační počty a tři stavové dotazy synchronizace zůstávají.

Migrace `20261202230000_add_correspondence_conversations.exs` aditivně zakládá
samostatné UUID konverzací a doplňuje FK zprávy, normalizované Message-ID,
In-Reply-To/References, stav doplnění hlaviček a indexy včetně GIN. Každá dosavadní
zpráva dostane vlastní konverzaci. Běžné jednoznačné historické Message-ID se
normalizuje; chybné nebo vícenásobné ID se jako kotva nepoužije. Obsahové otisky
ani původní Message-ID se nemění. Nové parsování doplňuje pouze metadata vláken.
Normalizace zachovává velikost písmen identifikátoru, odstraňuje obalové závorky,
přijímá jen bracketed ID s @ a omezuje velikost hlavičky i počet References.

Seskupení používá jednoznačné identifikátory odpovědí a nejbližší dostupné
References, nikoli shodný předmět, kontakt nebo text citace. Chybějící rodič
ponechá zprávu samostatně do jeho příchodu; pozdější příchod propojí přímé odpovědi.
Cykly se řeší slučováním identit bez rekurzivního průchodu. Nová zpráva s kolidujícím
Message-ID zůstane samostatná, obě původní těla zůstanou uložená a UI upozorní na
nejednoznačnost. Již existující vazby u kolize jsou viditelně k ruční kontrole;
nové automatické vazby nepoužijí kolidující ID jako kotvu.

Import a ruční opravy serializuje transakční advisory lock nad seskupováním.
**Oddělit do nového vlákna** oddělí konkrétní zprávu a ochrání obě konverzace jako
ruční rozhodnutí. **Sloučit s…** po vyhledání cíle přesune pouze identitu seskupení
všech zpráv zdrojové konverzace, zachová všechna těla i přiřazení. Ručně oddělené
konverzace se při dalším importu automaticky nespojí. Nová jednoznačná odpověď se
může připojit k jedné ruční konverzaci, ale nepřemostí dvě ručně oddělené skupiny.

Výchozí přehled pošty i sekce Komunikace u rezervace nyní ukazují vlákna po 20:
účastníky (nejvýše 30 adres v souhrnu), předmět, poslední aktivitu v Praze, náhled
nejvýše 180 znaků a celkové/nepřečtené počty. Více přiřazených pobytů i nedoplněné
nebo neověřitelné hlavičky jsou viditelně označené. Hledání vybírá vlákna podle
metadat zpráv. Souhrn popisuje celou relevantní konverzaci; v detailu rezervace
nebo nepřiřazených se otevírají pouze zprávy odpovídající danému rozsahu, s jasným
upozorněním na toto omezení. Irelevantní zprávy zůstávají skryté a nezvyšují počty.

Uvnitř je chronologická konverzace stránkovaná v SQL po 20 zprávách. **Přejít na
první nepřečtenou** najde stránku a přesune pozornost na konkrétní zprávu bez
načtení těla či změny přečtenosti. **Číst zprávu** nadále označí jen zpřístupněný
text; otevření vlákna nepřečte skryté zprávy. Samostatná akce označení zobrazení
konverzace přečtené výslovně zahrnuje všechny příchozí zprávy odpovídající rozsahu,
i mimo aktuální stránku. Citace zůstávají v plném escapovaném textu, bez vzdálených
obrázků. Původní jednotlivý přehled a kompaktní návrhy přiřazení zůstávají dostupné
přepínačem **Zprávy jednotlivě a návrhy přiřazení** (`view=messages`).

Ruční akce **Doplnit hlavičky starší pošty** zařazuje unikátní úlohu pro každou
povolenou složku. Každý běh přečte nejvýše 20 dosud nedoplněných zpráv jen ze
zdrojových výskytů v aktuální UIDVALIDITY. Používá stávající čtecí IMAP fetch a
limity velikosti. Doplní metadata pouze po shodě původního obsahového otisku;
změněný nebo nedostupný obsah nepřepíše, uloží bezpečnou kategorii a přeskočí jej
do explicitního opakování. Další dávku spouští obsluha znovu. Běh neaktualizuje
importní kurzor ani čas úspěšné importní dávky a nemění schránku. Žádné nové env.

Ověření: **76 cílených testů prošlo** (nové seskupování a LiveView vláken,
synchronizace včetně backfillu, dosavadní jednotlivý přehled, MIME, IMAP,
přiřazovací návrhy, dashboard, hledání rezervací a rozesílka). Pokryté pozdní
rodiče, References, stejný předmět bez vazby, cykly, kolize, ruční rozdělení/sloučení,
přečtenost skrytých zpráv, přesun na první nepřečtenou, více pobytů a scoped čtení,
konstantní počet dotazů pro krátký a delší seznam i SQL stránkování. Backfill testy
ověřují shodu obsahu, zachování přečtenosti/irelevance, hranici 20 a starou
UIDVALIDITY. Testovací zdroje jsou izolované; skutečná schránka ani odesílání nebyly
použity. Migrace ověřena down/up i nad dosavadní zprávou s ručním rozhodnutím a
lokální nepřečteností. Kompilace s kontrolou varování, projektový formatter,
whitespace a syntaktická kontrola změněného JavaScriptu prošly na připnutém
Elixir/OTP. Celou sadu a výsledek CI ověří zadavatel, na CI se nečeká.

Předání další etapě: následují stavy vyřízení a připomenutí (etapa 3). Přečtenost
zůstává nezávislá na vyřízení a přiřazení je na jednotlivých zprávách. Zachovat
ruční hranice konverzací, deduplikaci, irelevanci i admin PIN. Před nasazením spustit
migrace první a druhé etapy. Pilot na skutečné izolované schránce nadále zbývá;
odpovědi se stále odesílají z e-mailového klientu. AI, odpovědi a zakládání rezervací
se v této etapě neimplementují.


### Rebase PR #178 a identifikace nečitelných zpráv (02.12. 2026)

Po sloučení #177 zadavatelem načten aktuální origin/main (`807c058`) a větev PR
#178 na něj rebazována bez konfliktů. Základ PR přesměrován z implementační větve
první etapy na main; PR už nečeká na sloučení #177.

Na další požadavek doplněn odesílatel a předmět u chybových výskytů. Aditivní
migrace `20261202233000_add_mail_error_headers.exs` přidává dva nullable sloupce.
Při chybě MIME se hlavičky čtou samostatně z omezeného úvodu, nezávisle na těle;
podporují encoded words a dostupné charsety, nečitelné hlavičky mají bezpečný
textový fallback. U příliš velkých zpráv se přes BODY.PEEK přečte nejvýše 16 KiB
From/Subject bez stahování těla nebo příloh. Uložený náhled každého údaje má
nejvýše 512 Unicode znaků, neobsahuje řídicí znaky a UI ho escapuje. Nejde o
ověřenou identitu odesílatele. Obsah ani původní hlavičky se nelogují.

Dosavadní chyby doplní náhled při výslovném **Zkusit znovu**, pokud zdroj stále
existuje a souhlasí UIDVALIDITY. Nedostupné údaje jsou v UI označené; úspěšné načtení
náhledy vyčistí. Nepřibyly SQL dotazy ani N+1, jen metadata ve stávajícím hromadném
dotazu na nejvýše 30 chyb. PIN, importní limity, ruční rozhodnutí a irelevance se
nemění. Žádné nové env proměnné.

Ověření: 53 cílených testů MIME, IMAP transportu, synchronizace, jednotlivého
přehledu a vláken prošlo. Doplněné pokrytí encoded words, folded headers, hranice
hlaviček vůči tělu, řídicích znaků, limitů včetně kombinujících Unicode znaků,
identifikace příliš velké zprávy přes čtecí IMAP, uložení a vyčištění náhledu po
retry i HTML escapování v přehledu. Po doplnění limitu Unicode znovu prošlo 8 testů
MIME. Migrace ověřena down/up na izolovaném PostgreSQL 17; kompilace s kontrolou
varování, projektový formatter a whitespace prošly na připnutém toolchainu.
Skutečná schránka ani odesílání nebyly použity; celou sadu a výsledek CI ověří
zadavatel, na CI se nečeká.


### Kompaktní souhrn pošty v nadpisech (02.12. 2026)

Na požadavek zadavatele přesunut souhrn pošty do řádku s nadpisem hlavního přehledu
a seznamu rezervací. Samostatný vysoký panel odstraněn. Souhrn tvoří jediný malý
řádek: Pošta, ikonové odkazy s počtem nepřečtených a nepřiřazených a ikonové
spuštění synchronizace. Úplné popisky počtů, stavy složek, poslední úspěšná dávka
a chyba jsou v nápovědě při najetí; textové popisky zůstávají dostupné čtečkám.
Probíhající synchronizace otáčí ikonou, chyby ji zvýrazní červeně a vypnutá
synchronizace má neaktivní tlačítko. Na úzké obrazovce se souhrn může přesunout
pod nadpis, samotný souhrn se nezalamuje. Formulář nové/úpravy rezervace už poštovní
souhrn nezobrazuje.

Jde o změnu prezentace, bez nových dotazů, migrací nebo konfigurace. Kompilace
s kontrolou varování, projektový formatter a whitespace prošly. Lokální testy
pro tuto vzhledovou úpravu nebyly spuštěny; výsledek CI ověří zadavatel.


### Etapa 3: vyřízení a připomenutí (02.12. 2026)

PR #178 ověřeno jako sloučené. Větev `feat/mail-workflow-reminders` založena
z čerstvě načteného `origin/main` (`adface6`), bez závislosti na otevřeném PR.
Zadavatel před implementací schválil obchodní pravidla i konkrétní hromadné
SQL dotazy bez N+1:

- Dosavadní konverzace jsou Vyřízeno. Nová relevantní příchozí zpráva od pevné
  aktivace etapy 3 včetně nastaví Čeká na naši odpověď, znovu otevře vyřízenou
  konverzaci a zruší její odložení. Používá INTERNALDATE, při absenci datum zprávy.
  Starší dodatečný import, kopie a backfill stav znovu nenastavují. Odchozí import
  stav nemění; Čekáme na hosta je ruční volba. Nepřečtenost zůstává nezávislá.
- Připomenutí zachová pracovní stav, do termínu odloží konverzaci z čekající práce
  a po termínu ji vrátí do jejího stavu a filtru Připomenutí. Lze změnit i zrušit;
  Vyřízeno je zruší. Zadání a zobrazení jsou Europe/Prague, uložení UTC. PostgreSQL
  převod odmítá neexistující i dvojznačný čas při změnách letního času.
- Splatnost je odvozená z jediného uloženého termínu přímo v SQL. Není doručovací
  worker ani další záznam připomenutí, takže retry/restart nemá co duplikovat.
  Splatné připomenutí zůstane viditelné do explicitní změny nebo nové příchozí
  zprávy. Otevřené přehledy se obnovují přibližně po 3 sekundách i bez IMAP běhu.
- Sloučení ruční i automatické zachová prioritně Čeká na naši odpověď, potom
  Čekáme na hosta, potom Vyřízeno, s nejbližším připomenutím aktivních vláken.
  Pokud je některé aktivní vlákno bez odložení, výsledek se neodloží. Rozdělení
  kopíruje stav i termín a zachovává je původnímu vláknu. Prázdné a pouze
  irelevantní konverzace nevytvářejí práci a nepřispívají ke sloučenému stavu.

Migrace `20261202234000_add_conversation_workflow.exs` aditivně přidává stav,
termín, čas a původ poslední změny ke konverzaci, index a databázové omezení stavů,
samostatnou pevnou aktivaci a příznak prvního zpracování logické zprávy.
Dosavadní zprávy označí jako již zpracované, stav existujících konverzací je
Vyřízeno s časem aktivace. Spustit před novou aplikací. Bez nových env proměnných,
závislostí nebo Oban front. Původní aktivace lokální nepřečtenosti se nemění.

Kontext serializuje změny stejným transakčním zámkem jako seskupování/import.
Záznam poslední změny rozlišuje obsluhu za PINem, příchozí zprávu, počáteční
import, migraci a opravy seskupení; nepředstírá individuální účet ani úplný audit.
Ruční akce ověřují relevantní zprávu ve zvoleném rozsahu. Stav platí pro celou
konverzaci i při pohledu jen na část zpráv pobytu.

Přehled vláken má filtr práce, kompaktní stav a termín v řádku a rozbalení
Vyřízení pro ruční změny a připomenutí. Hlavní přehled a seznam rezervací mají
ve stávajícím malém řádku ikonové počty čekající práce, odložení a připomenutí
s odkazy a přístupnými popisky. Globální počty stále používají jeden agregační
dotaz nad relevantními logickými zprávami a unikátními konverzacemi; přehled
vláken jeden stránkovaný agregovaný dotaz s JOINem na stav. Žádné dotazy v cyklu
vykreslování ani propojení s výskyty. Čtení IMAP ani přiřazení se nerozšiřuje.

Doplněny kontextové testy cutoffu, stavů nezávislých na čtení, znovuotevření,
opakovaného zpracování, připomenutí a splatnosti bez workeru, změny/zrušení,
irelevance, sloučení/rozdělení, pražského zimního/letního času a přechodů DST,
a konstantního počtu dotazů pro 1 a 23 konverzací. Rozšířen test synchronizace
s kopií a změnou UIDVALIDITY o zachování vyřízení a historický cutoff.
LiveView test pokrývá ruční stav, odložení a zrušení přes filtry; přidána chráněná
cesta připomenutí do testu PINu.

Skutečně provedeno: doplnění zamčených závislostí pomocí `MIX_ENV=test mix deps.get`
(beze změny mix.lock), kompilace `MIX_ENV=test mix compile --warnings-as-errors`,
formátování změněných souborů, celoprojektové `MIX_ENV=test mix format --check-formatted`
a `git diff --check` na Elixir 1.20.4 / OTP 29.1. Lokální testy ani migrace nad
běžící DB nebyly spuštěny podle výchozího režimu AGENTS.md; jejich výsledek
neprohlašujeme za ověřený. Skutečná schránka, odesílání a interaktivní prohlížeč
nebyly použity. Na CI se nečeká a jeho stav se neprochází; ověří zadavatel.

### Oprava okamžitého odfiltrování otevřené zprávy v PR #179

Na výslovnou žádost zadavatele zkontrolován log selhaného jobu
`143822996900` nad původní revizí PR `c57dacb`. Z 1424 testů selhal jediný:
po otevření zprávy ve filtru nepřečtených zmizel právě zpřístupněný text.
Nový refresh token obsahoval počty pošty i aktuální čas; čtecí akce přes
`:mail_changed` proto okamžitě vyvolala opětovné načtení filtrovaného seznamu.
Přečtená zpráva už filtrem neprošla.

Refresh token nyní používá stav synchronizace a explicitní revizi posouvanou
jen při pravidelném `:refresh_mail`. Čtecí akce ihned aktualizuje souhrn, ale
otevřený text ponechá do dalšího tiku. Tik dál obnovuje seznamy a vrací splatné
konverzace do pozornosti i bez změny IMAP. Nevznikají nové dotazy ani N+1.
Doplněno regresní ověření obou kroků a návratu připomenutí na tiku. Formulář
filtru má stabilní ID, čímž se odstranilo související varování LiveView.

Skutečné ověření opravy: **51 cílených testů prošlo** v souborech
`correspondence_live_test.exs`, `correspondence_workflow_test.exs`,
`correspondence_threading_test.exs`, `correspondence_sync_test.exs` a
`dashboard_live_test.exs`. Spuštěny přes `PGUSER=elixir PGPASSWORD='' mix test …`
na izolovaném PostgreSQL 17 v kontejneru; příprava čisté testovací databáze
úspěšně aplikovala migrace včetně etapy 3. Prošla kompilace s kontrolou varování,
formátování změněných souborů, celoprojektový formatter a `git diff --check`
na připnutém toolchainu. Tímto jsou doplněny původní limity lokálního ověření
uvedené výše. Bez změny migrace nebo konfigurace, bez skutečné schránky
nebo odesílání. Celá sada nebyla lokálně spuštěna; na nový běh CI se nečeká.


### Etapa 4a: uložené koncepty a ruční šablony (03.12. 2026)

Nová větev vychází přímo ze sloučeného #182, bez oprav předchozí etapy.
**Odpovědět** u zprávy i konverzace otevírá sdílený koncept; akce u vlákna vybere
nejnovější relevantní zprávu v aktuálním rozsahu, i mimo aktuální stránku.
To/Cc, předmět, prostý text a podpis jsou upravitelné. Koncept je jeden pro zdrojovou
zprávu, uložený změnami formuláře; zavření ho nezahazuje. Po obnovení stránky nebo
spojení jej lze znovu otevřít. Stav Uloženo potvrzuje zápis na server, nikoli dosud
neodeslané změny během výpadku spojení. Zahození je samostatná potvrzovaná akce.
Optimistický zámek odmítá staré změny i staré zahození z jiného okna.

Čtyři šablony pokrývají příjezd, počty hostů, stravování a kontakt. Příjezdové datum
se bere pouze z explicitního přiřazení zdrojové zprávy, ne z jiného pobytu ve stejném
vlákně. Chybějící údaje zůstanou jako viditelné proměnné s krátkým upozorněním.
Použití šablony výslovně nahrazuje text, podpis zachovává.

Aditivní migrace `20261203010000_add_correspondence_drafts.exs` přidává koncepty
s unikátní zdrojovou zprávou a verzí a nullable metadata Reply-To/To/Cc.
Nové importy je uchovávají; stará metadata lze doplnit existující omezenou akcí
pro hlavičky jen při shodě původního otisku. Otisky, obsah, přiřazení, přečtenost,
vyřízení ani čtecí IMAP se nemění. Neúplné historické hlavičky editor označí ke
kontrole. Odpověď preferuje validní Reply-To, jinak odesílatele; u odchozí zprávy
příjemce. Odpovědět všem je samostatná výslovná volba s viditelným To/Cc;
konfigurované vlastní adresy a odchozí alias se vynechávají. Citace nejsou zdrojem
adresátů. Text se vykresluje escapovaný.

Dotazy přehledů pošty zůstávají beze změny. Editor načítá jen metadata jedné
zdrojové zprávy a jeden koncept na vyžádání; nic se nenačítá v cyklu řádků.
Počet dotazů nezávisí na počtu zpráv, ověřeno regresním testem. PIN i omezení
rozsahu se kontrolují přes existující stránky a znovu v kontextu při zápisu.
Žádná nová konfigurace, závislost, fronta ani odesílání. Migraci spustit před aplikací.

Zbývá etapa 4b: ověření izolovaného SMTP účtu, konfigurovaná ověřená From identita,
zmrazený outbox, konzervativní nejasný výsledek bez automatického opakovaného
odeslání, threading a propojení providerem vytvořené IMAP kopie. Dosavadní
GuestEmails rozesílka se nemění.


Ověření dodávky 4a: **53 cílených testů**, **1455 testů celé Elixir sady**
(seed `839001`) a **11 JavaScriptových testů** prošlo. Doplněné testy pokrývají
uložení/zahození, souběžnou starou verzi, rozsah/irelevanci, Reply-To a To/Cc,
neúplnou historii, limity textu a předmětu, escapování, přímé odpovědi v obou
pohledech, ověřené datum šablony, neměnnost obsahového otisku a hromadné
načítání bez zdrojových těl. Žádné testy nepadaly; očekávaná varování simulovaných
chyb IMAP/ABRA a kontejnerového Chromia nejsou selháním sady.

Headless Chromium ověřil desktop 1440 px a mobil 390 px: otevření a zavření,
persistenci po reloadu, odpověď všem, šablonu, bezpečný prostý text a absenci
horizontálního přetékání či JavaScriptových chyb. Migrace ověřena down/up na
oddělené testovací databázi. Připnutý Elixir 1.20.4 / OTP 29.1: projektové
formátování, kompilace s kontrolou varování, asset build a whitespace prošly.
Skutečný SMTP účet ani reálné odesílání nebyly použity; kontrola GitHub CI se
nepolluje a zůstává na zadavateli.


### Etapa 4b: SMTP odpovědi a trvalý outbox (03.12. 2026)

PR #183 při pokračování stále otevřené, main znovu načten na `8df5c37`.
Odesílání doplněno do stejného PR. Zadavatel upřesnil, že nemá izolovaný účet,
a schválil implementaci s testovacím transportem; ostré ověření provede sám.
Původní požadavek izolovaného účtu tedy není podmínkou implementace ani PR.

Nová aditivní migrace `20261203020000_add_correspondence_outbox.exs` přidává neměnnou
MIME kopii, Message-ID, snapshot adresátů/textu a explicitního přiřazení zdroje,
stavy queued/sending/accepted/failed/unknown, číslo pokusu a ověření serverové kopie.
Koncept se zmrazí atomicky s outboxem a Oban úlohou. Dvojklik vrátí stejný záznam.
Další úpravy nemění už zařazený obsah; po terminálním výsledku je dostupná nová
odpověď. Nová fronta `mailbox_replies` a minutový reconciler jsou v konfiguraci.

Transport `gen_smtp` 1.3.0 používá ověření certifikátu a hostname, TLS 1.2/1.3,
povinnou autentizaci, přímý relay a nulové knihovní retry. Výlučné převzetí pokusu
se zapíše před sítí. Timeout nebo pád po možném přijetí není bezpečně opakovatelný;
vytvoří Nejasný výsledek. Přerušený stav Odesílání po pěti minutách vrací reconciler
do stejné kategorie, nikdy do automatického odeslání. Znovu lze odeslat jen
jednoznačně odmítnutý nebo obsluhou ověřený neodeslaný pokus, s novým číslem
pokusu a výslovným potvrzením. Stará úloha novější pokus nepřevezme.

Po SMTP přijetí vznikne místní odchozí zpráva v konverzaci zdroje. Přesná serverová
kopie ji později doplní o IMAP výskyt bez duplicity, přijetí může potvrdit i dříve
než výsledek SMTP nebo po timeoutu. Shoda vyžaduje identifikátor i obsahový otisk;
kolizní nebo providerem změněný obsah zůstane samostatný. Pouhá přítomnost ID nikdy
nezahazuje obsah. Zdrojová přečtenost, vyřízení, ruční rozhodnutí a průběžný import
se zachovávají. Po explicitní odpovědi se převezme jen přiřazení zdrojové zprávy,
nepoužijí se návrhy ani jiný pobyt ve vlákně. Resend rozesílka se nemění.

Aktuální stav a historie jsou v otevřeném editoru a obnovují se tikem přehledu.
Jediný SQL dotaz načte nejvýše 20 snapshotů včetně kontroly rozsahu a místního času.
V seznamech nevznikají nové dotazy pro řádky. Schvalování širšího zobrazení stavů
v přehledu neblokuje tuto samostatnou cestu v editoru. Konfigurace SMTP, rozlišení
přijetí od doručení, bezpečný postup pro nejasný výsledek a návod pro ostrý test jsou
v MAILBOX_SYNC.md. Aplikovat obě migrace etapy 4 před novou aplikací.


Ověření dodávky 4b na připnutém Elixir 1.20.4 / OTP 29.1 a izolované PostgreSQL 17:
**1473 testů celé Elixir sady prošlo**, **11 JavaScriptových testů prošlo**.
Cíleně prošlo 61 testů před závěrečným doplněním případů opožděné kopie; finálních
36 testů outboxu a korespondence LiveView včetně těchto případů rovněž prošlo.
Pokryté přesné zmrazení, dvojklik, konkurenční worker, stará úloha, scope/irelevance,
šablonové proměnné a hlavičky, SMTP konfigurace a identity, TLS a vypnuté retry,
jednoznačné odmítnutí, timeout a výjimka, restart, oprava chybějící úlohy, ruční
uzavření, threading a deduplikace IMAP kopie před/po výsledku, kolizní obsah a
zachování pozdějšího ručního odpojení. Opožděná kopie po ručním potvrzení neodeslání
potvrdí přijetí a zastaví ještě nezačatý opakovaný pokus.

Test formuláře našel při implementaci nepodporovanou prázdnou MIME hlavičku Cc;
encoder ji nyní při prázdné Kopii vynechá. Nešlo o problém starých dat ani nutnost
měnit dřívější testy. Konečné sady nemají žádné pády. Headless Chromium ověřil
odeslání na desktopu 1440 px, nejasný výsledek na mobilu 390 px, reload bez retry,
ruční potvrzení a opakování, escapování a nepřetékání. Falešný SMTP klient zaznamenal
přesně tři očekávané požadavky (jedno přijetí, jeden timeout a jeden ruční retry),
nikoli skutečné odeslání. Migrace outboxu prošla down/up na zvláštní testovací DB.
Projektový formatter, kompilace bez varování, asset build a whitespace prošly.
Skutečný SMTP server a jeho automatickou kopii ověří zadavatel podle provozního
návodu. GitHub CI se neprochází ani nečeká; výsledek ověří zadavatel.


### Oprava kopie Odeslané pošty po ostrém testu (03.12. 2026)

Zadavatel potvrdil, že SMTP odesílání funguje, ale serverová Odeslaná pošta neobsahuje
kopii. Původní předpoklad, že ji vytváří poskytovatel, tedy neplatí; čtecí import
nemůže nahradit její uložení. Na výslovný požadavek založena nová větev
`fix/mail-sent-copy` z čerstvého main `7ad6676`, kde je #183 již sloučené.

Nové přijaté odpovědi mají samostatnou Oban úlohu pro IMAP APPEND přesné zmrazené
MIME zprávy do `MAILBOX_SENT_FOLDER`, se Seen a časem přijetí SMTP. SMTP výsledek
se commituje před zařazením kopie; chyba kopie jej nemění ani nevolá SMTP znovu.
Režim nových odpovědí je standardně `MAILBOX_SENT_COPY_MODE=imap`, nepovinné `server`
ponechá skutečně automatickou archivaci poskytovateli. Použije se stávající IMAP
konfigurace. Původní importní cesta zůstává čtecí.

Před zápisem se ověří UID SEARCH + bounded BODY.PEEK podle identifikátoru i obsahu.
Známá kopie se použije bez APPEND; nečitelná nebo kolizní shoda zápis blokuje.
Převzetí a fáze možného zápisu jsou trvalé a chráněné zámkem. Ztracené potvrzení
nebo restart po možném APPEND vede pouze k ověřování, nikoli k automatickému
opakovanému zápisu. APPENDUID se uchová, ale server bez této odpovědi je podporován.
Neexistující složka se nevytváří. Se stavem nejistoty souvisí výslovně potvrzovaný
retry kopie až po pětiminutovém odstupu; ani tento krok nikdy neopakuje SMTP.
Omezení atomické idempotence a souběžných externích zapisovačů jsou popsány v
MAILBOX_SYNC.md spolu s odkazy na RFC 9051 a RFC 4315.

Migrace `20261203030000_add_sent_copy_workflow.exs` aditivně přidává stav kopie,
pokus, cíl, čas fáze a APPENDUID metadata a indexy. Staré odpovědi dostanou režim
server a neukládají se hromadně bez pokynu. V editoru přijaté odpovědi je **Uložit
kopii** i pro již odeslaný místní záznam. Historie a stavy zůstávají jedním SQL
dotazem; naplánování obnovy používá omezený hromadný dotaz a bulk insert úloh.
Žádné nové dotazy pro jednotlivé řádky přehledu. Zachované zůstávají admin PIN,
přečtenost, obsah, přiřazení, vyřízení, trvalé importní kopie a původní rozesílka.


Ověření opravy: **63 cílených testů**, **1493 testů celé Elixir sady**
(seed `659176`) a **11 JavaScriptových testů** prošlo. Doplněné pokrytí synchronizovaného
literálu v oktetech, Seen/INTERNALDATE, APPENDUID i serveru bez něj, odmítnutí před
tělem a ztraceného potvrzení po těle, bounded hledání s ověřením obsahu, samostatné
fronty, souběhu, restartu před/po zápisu, starého pokusu, účtu a cílové složky,
SMTP nejasnosti bez falešného potvrzení kopií, starých odpovědí a jednoho dotazu
na historii. Cílený test data kopie ověřil použití potvrzení SMTP místo času
vytvoření konceptu; ukládání zachovává samotnou MIME hlavičku Date.

Headless Chromium prošel na desktopu 1440 px a mobilu 390 px: ruční uložení staré
kopie bez SMTP, nové odeslání s automatickou kopií, ztracené potvrzení kopie, reload
a ověření nalezené kopie bez dalšího APPEND či SMTP. Simulované čítače skončily
na 2 SMTP a 3 APPEND, přesně podle záměrných akcí, bez JS chyb a horizontálního
přetékání. Migrace prošla down/up na zvláštní testovací DB. Projektový formatter,
kompilace s kontrolou varování, asset build a whitespace prošly na Elixir 1.20.4 /
OTP 29.1. Skutečná schránka ani reálné odesílání nebyly použity; ostrý APPEND ověří
zadavatel po nasazení. Na GitHub CI se nečeká a stav se nepolluje.


### Dodávka 5 — AI návrh odpovědi (03.12. 2026)

Samostatná etapa na větvi `feat/mail-ai-replies` navazuje na sloučené #183 a #184.
Oprava kopie Odeslané pošty zůstává beze změny. Zadavatel schválil kontext nejvýše
8 zpráv / 24 000 znaků, bez příloh a fakturace, s termínem, stavem a počty hostů
explicitně přiřazené rezervace. Schválil také načítání jedním omezeným dotazem
na zprávy a jedním na pobyt pouze na kliknutí, bez dotazů pro jednotlivé řádky.
Výběr rozumného středního modelu delegoval: výchozí **gpt-5.4-mini**, samostatně
konfigurovatelný. Používá zavedené Req + Responses API, strict JSON schema,
`store: false`, bez nástrojů a bez automatického opakování.

Editor má volitelný záměr, **Navrhnout odpověď**, oddělený náhled s upozorněními
a **Převzít do konceptu**. Návrh nic neukládá sám. Převzetí mění pouze tělo a
vyžaduje původní ID/verzi konceptu; současná ruční úprava, poslední změna odeslaná
s formulářem, jiné okno a zmrazený outbox mají přednost. Po převzetí se text běžně
upravuje. Odeslání je stále samostatné ruční SMTP workflow. Chyby API, timeout,
odmítnutí a neplatné výstupy zachovají ruční koncept. AI nemá přístup ke změnám
rezervace, adresátů, přiřazení, vyřízení, přečtenosti nebo fakturaci.

V každém kontextu je vždy zdrojová zpráva, ostatní pocházejí jen ze stejného vlákna
a stejného přiřazení. Předává se maximálně 200 znaků předmětu a 2800 znaků textu
každé zprávy; hlavičkové kontakty, poznámky, podpisy a obsah konceptu se samostatně
nepředávají. Osobní údaje uvnitř výřezu e-mailu se neanonymizují. Kontext je vždy
neúplný a UI vyžaduje kontrolu termínů a slibů. Prompt vyžaduje upozornění na rozpory,
chybějící údaje a nepodložené sliby; strukturální validace nedokazuje pravdivost.

Provozní konfigurace, limity (1000 znaků záměru, 3000 tokenů výstupu, 45 s receive
timeout), ruční opakování a omezení testování jsou v `MAILBOX_SYNC.md`. Funkce je
výchozím nastavením vypnutá a nepotřebuje migraci ani novou závislost. Náhled a
záměr žijí pouze v editoru, zatímco ruční koncept je nadále trvalý a sdílený.
Zbývají etapy 6–8 a provozní vyhodnocení návrhů po zapnutí zadavatelem.

Ověření dodávky 5 na připnutém Elixir 1.20.4 / OTP 29.1 a PostgreSQL 17:
**147 testů korespondence a LiveView prošlo** (seed `494310`), včetně API přes
Req.Test, podvržených instrukcí jako dat, požadovaných pravidel pro rozporné termíny
a nepodložené sliby, timeoutu/odmítnutí/neplatného výstupu, zachování ručního
odesílání po chybě, souběžných úprav, zmrazeného outboxu a konstantního počtu dotazů.
**11 JS testů**, asset build, projektový formatter, kompilace bez varování a
`git diff --check` prošly. Kompletní aplikační sada nebyla v této etapě spouštěna;
GitHub CI se nečeká ani nepolluje, výsledek ověří zadavatel.

Headless Chromium prošel na šířkách 1440 a 390 px: otevření AI panelu, záměr,
asynchronní náhled, výslovné převzetí a následná ruční úprava, bez JS chyb a
horizontálního přetékání. Použil falešnou odpověď přes Req.Test a samostatnou
browser databázi, bez skutečného volání OpenAI a bez SMTP. Ověření našlo a opravilo
chybějící typ UUID ve fragmentu SQL řazení a zavírání původního HTML details při
překreslení; panel nyní udržuje výslovný stav rozbalení. Počáteční testy blokovaly
chybějící závislosti a neběžící DB; po instalaci zamčených závislostí a spuštění
izolovaného PostgreSQL byly spustitelné. Při mezikontrole sdílená browser fixture
ovlivnila globální počty ve čtyřech testech; browser byl přesunut do samostatné DB
a celá výše uvedená sada znovu prošla na čisté testovací databázi.


### Dodávka 6a — ruční založení rezervace z pošty (03.12. 2026)

Nová větev `feat/mail-booking-creation` vychází z main `7c8b405`, kde je etapa 5
sloučená. Podle plánu se nejprve dodává ruční cesta bez nové AI integrace.
**Vytvořit rezervaci** je u zprávy i otevřeného vlákna a vede do stávajícího
rezervačního formuláře. Z hlavičky se nabídne upravitelný kontakt; termín, počty,
stravování a poznámky doplňuje obsluha, nejsou odhadovány z textu e-mailu.
Přesná adresa nebo ručně propojený kontakt nabídnou existující hosty k výslovnému
výběru. Doména sama totožnost neurčuje. Po výběru hosta se zobrazí nejvýše deset
jeho posledních nesmazaných rezervací s odkazy pro kontrolu duplicity.

Zdrojové zprávy se vybírají výslovně, bez výchozího přiřazení: po 20 na stránku,
nejvýše 200 v jednom uložení. Výběr se zachová přes stránky a konečný seznam
pochází z odeslaného formuláře, takže poslední změna checkboxu nezávisí na
asynchronní aktualizaci jiné komponenty. Každý zdroj má datum v Praze, předmět,
kontakt a escapovaný výřez nejvýše 4000 znaků s odkazem na celou místní zprávu.
Přiřazené nebo irelevantní zdroje jsou zřetelně označené a nelze je tiše přesunout;
konflikt se řeší ručně v poště a novým otevřením formuláře.

Podpisovaný odkaz obsahuje samostatné UUID požadavku, zdroj a rozsah viditelnosti,
platí 30 dní a při reloadu se nezmění. Před uložení není v databázi ani host,
rezervace, nová vazba, ani záznam požadavku. I formulář nového hosta v tomto
průchodu pouze připraví editovatelná data. Uložení serializuje korespondenci,
uzamkne vybrané zprávy ve stabilním pořadí a znovu ověří jejich rozsah, vlákno,
přiřazení a irelevanci. Použije původní `Bookings.save_booking_with_rooms`,
validace dostupnosti a unikátnost hosta/termínu. Host, rezervace, ruční přiřazení
a trvalý záznam původu vzniknou v jedné transakci; chyba v libovolné části vše
vrací. Opakování stejného požadavku vrátí původní rezervaci bez dalších zápisů.
Nové otevření akce má nové UUID; možné existující pobyty proto dál vyžadují kontrolu.

Migrace `20261203050000_add_mail_booking_creations.exs` přidává pouze tabulku
původu a idempotence. V detailu rezervace zůstávají odkazy na podklady i po
pozdějším ručním odpojení zpráv. Stávající účetní dokumenty, SMTP, outbox, PIN,
přečtenost, obsah pošty, hranice vláken a vyřízení se nemění. Běžné vytvoření
rezervace nadále vytvoří svůj výchozí interní účet podle stávajícího kontextu;
žádný vydaný dokument ani externí účetní požadavek tím nevzniká.

Zadavatel před implementací schválil řešení N+1: jeden stránkovaný dotaz na zdroje
s přiřazením, hromadné zamčení a načtení vybraných ID a jeden omezený dotaz na
rezervace zvoleného hosta. Nabídka přesných kontaktů i zobrazení podkladů používají
vlastní hromadný dotaz, nikoli dotazy pro jednotlivé řádky. Přiřazení je bulk upsert;
přehledy pošty nedostaly žádné nové databázové dotazy.

Doplněné kontextové a LiveView testy pokrývají idempotenci, připraveného hosta,
rollback při chybě termínu či obsazenosti, výběr napříč stránkami, konflikty po
otevření formuláře, cizí vlákna/rozsahy, přesné kontakty bez doménových odhadů,
trvalé podklady, konstantní počet dotazů, PIN a bezpečné vykreslení.
Při kontrole byl nalezen striktní boolean operátor nad volitelným kontextem,
který shazoval render rezervačního formuláře. Kvůli reprodukci a opravě byly podle
výjimky v AGENTS.md spuštěny cílené lokální testy: **54 prošlo** (seed `173631`),
včetně nové kontextové/LiveView sady a původních rezervačních a poštovních průchodů.
Pomocná testovací funkce byla přejmenována kvůli kolizi s Phoenix makrem `path/2`;
test prázdné volby hosta nyní respektuje vynechaný HTML atribut value. Konečná sada
nemá pády. Kompletní aplikační ani browser sada nebyla spouštěna a CI se nečeká
ani nepolluje; jeho výsledky ověří zadavatel.
Na připnutém Elixir 1.20.4 / OTP 29.1 prošel projektový formatter, kompilace bez
varování, build assetů a `git diff --check`. Migrace up je použitá v testovací DB;
rollback nebyl cvičen. Žádné skutečné API ani SMTP volání.

Zbývá volitelná AI extrakce hodnot se zdrojovými citacemi v etapě 6b a etapy 7–8.
Ruční cesta ji nevyžaduje; pravidla budoucího modelu ani rozsah externího zpracování
se touto dodávkou nerozšiřují.


### Doplňky ve stejném PR #187 — odesílání a mazání (04.12. 2026)

Na výslovný požadavek zadavatele zůstávají změny ve větvi
`feat/mail-booking-creation` a PR #187. Nejde o etapu 6b ani další AI rozšíření.
Odeslat i výslovné opakování jednoznačně neodeslaného pokusu fungují bez dalšího
dialogu. Chybějící předmět je samostatně označený v editoru a odmítnutý na serveru;
poslední ruční změny zůstávají uchované i po chybném odeslání. Nejasný SMTP výsledek
se stále automaticky neopakuje.

Jednotlivý e-mail lze po potvrzení trvale odstranit místně i ze známých serverových
výskytů. Přehled dříve irelevantních zpráv umožní vyčistit i starší skrytý spam.
Neměnná historie outboxu je chráněná; rezervace, vydané dokumenty a zbytek vláken
se nemění. Zůstává pouze technický otisk a cíle bez obsahu, aby import smazaný spam
nevrátil. Výslovné mazání je výjimka z dosavadního lokálního uchovávání; samotné
vzdálené smazání nadále neodstraňuje místní kopie.

Serverová operace vyžaduje UIDPLUS/IMAP4rev2, ověřenou UIDVALIDITY i obsahový otisk
a maže výhradně konkrétní UID přes UID STORE + UID EXPUNGE. Nevolá plošný EXPUNGE
ani CLOSE. Bezpečné opakování přijme i již nepřítomné UID; jiný obsah nebo změněné
identifikátory se nemažou. Lokální purge a Oban úloha vzniknou atomicky; stav
serveru a ruční opakování zůstanou dostupné i po výpadku. Nová migrace
`20261204010000_add_mail_deletions.exs` a fronta `mailbox_deletions` jsou popsané
v MAILBOX_SYNC.md včetně nevratnosti, rollbacku a omezení známých kopií.

Zadavatel schválil hromadné načtení výskytů při kliknutí, transakční odstranění
a jeden omezený dotaz na stav mazání, bez dotazů pro jednotlivé řádky přehledu.
Otisky pro import jsou načítané jedním dotazem pro dávku, jejich nové serverové
cíle se připojují atomicky. Konkrétní protokol vychází z RFC 4315 (UID EXPUNGE),
nikoli ze simulace obousměrné synchronizace.

Ověření doplňků: na připnutém Elixir 1.20.4 / OTP 29.1 prošlo **112 cílených
testů** (seed `998351`): mazání, IMAP protokol, import, outbox, původní etapa 6a
a LiveView pošty. Kontrola chyby předmětu odhalila možnost vrácení staršího textu
po rychlém submitu před autosave; chybová větev nyní zachová právě odeslané hodnoty.
Kvůli reprodukci a opravě této chyby byly podle výjimky AGENTS.md spuštěny lokální
regrese. Opravené je i testovací porovnání nil přes `is_nil`, nikoli `Repo.get_by`.
Výsledná sada nemá pády. Protokolové testy odmítají nesprávný obsah, namespace a
server bez UIDPLUS, pokrývají ztracené potvrzení a opakování bez další mutace.
Testy importu ověřují neobnovení obsahu, atomické přidání více nových UID a zachování
původních rezervací i interních účtů. Použity pouze falešné adaptéry a transporty.
Projektový formatter, kompilace bez varování, asset build a whitespace prošly;
migrace up se použila v testovací DB. Kompletní aplikační ani browser sada se
nespouštěla, rollback migrace ani ostrý IMAP se neověřovaly. CI ověří zadavatel;
jeho stav se nepolluje. Podrobnosti protokolu: RFC 4315 §2.1.


### Oprava blokování mazání dokončenou historií odeslání (04.12. 2026)

PR #187 je již sloučené v main `01556e1`; požadovaná oprava proto vzniká jako
samostatné navázání na main `207a0ab`, který obsahuje také aktualizaci plánu #189. Původní ochrana odmítala mazat každou zprávu
propojenou s outboxem, což zbytečně blokovalo běžný úklid po dokončené odpovědi.
Nově lze po přijetí nebo jednoznačném neodeslání smazat zdroj i odeslanou zprávu,
přičemž auditní snapshot příjemců, předmětu, těla, MIME a výsledku zůstane v outboxu.
Nejde o výmaz archivované historie odeslání. Živé odkazy se odpojí, původní ID
zůstanou evidovaná a odpověď se nepřesune do historie samostatných konceptů.

Ochrana zůstává pro queued/sending/unknown SMTP pokusy a pro aktivní či nejasné
ukládání kopie právě mazané odeslané zprávy. Čekající copy pokusy se při smazání
zruší změnou čísla pokusu, všechny copy vstupy a reconciler kontrolují příznak
smazání. Staré joby ani klienti nesmějí zprávu obnovit nebo znovu odeslat.
Smazání pouze původního e-mailu nepřeruší archivaci jiné zachované odpovědi.
APPENDUID se využije i před importem; neznámé UID potvrzené kopie vyvolá dohledání
synchronizací a zůstane nedokončené, dokud není smazání ověřitelné.

Schválené řešení N+1 načítá a zamyká související pokusy jedním dotazem a upravuje
vazby hromadně, bez nových dotazů pro jednotlivé řádky přehledu. Nová migrace
`20261204020000_allow_deleting_mail_with_delivery_history.exs` mění FK na SET NULL
a doplňuje původní ID; po použití mazání odmítne rollback se ztrátou těchto ID.
Provozní dokumentace rozlišuje smazání pošty od zachované auditní historie.

Kvůli opravě nahlášeného blokování byly spuštěny lokální regrese podle výjimky
AGENTS.md: **79 cílených testů prošlo**, seed `408877`. Pokryté i původní outbox,
SentCopies a LiveView, ztracené živé vazby, neměnnost auditního obsahu, zrušení
čekajících copy jobů a dohledání neimportované kopie bez obnovení zprávy.
Migrace up je použitá na testovací DB; žádné skutečné SMTP/IMAP volání.
Celá aplikační ani browser sada se nespouštěla; CI ověří zadavatel bez pollování.
Nejde o etapu 6b ani změnu směru dalšího plánu.
