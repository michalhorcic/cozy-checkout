# E-mailová komunikace u rezervace

- Stav: první implementační etapa připravena k ověření
- Vytvořeno: 2026-12-02
- Aktualizováno: 2026-12-02
- Související dokumentace: [E-maily hostům](../features/GUEST_EMAILS.md), [Fakturace ubytování](../features/BILLING.md)
- Ověřený základ: hlavní větev na commitu 72da97498f63b6c0e793b147b05769abb724bfd9

## Problém a očekávaný výsledek

Při otevření rezervace chce obsluha vidět, co host nebo škola napsali a co jim Jindřichův dům odpověděl. Dnes musí příslušné zprávy hledat v eM Clientu. Po dodání první verze půjde v detailu rezervace otevřít text přiřazených příchozích i odchozích zpráv, ručně opravit přiřazení a dohledat dosud nepřiřazenou zprávu.

## Současný stav

- BookingLive.Show načítá GuestEmails.list_booking_deliveries a v detailu už má sekci **Komunikace**. Ta eviduje předmět, příjemce a stav rozesílky z Cozy Checkoutu. Dokumentace výslovně rozlišuje přijetí zprávy poskytovatelem od doručení. Historická metadata sama neobsahují text zprávy.
- Bookings.CommunicationSummary hromadně počítá stavy uvítacích a fakturačních e-mailů pro přehled rezervací. Zobrazení korespondence na tento výpočet nenavazuje.
- Rezervace má termín a vazbu na hosta s kontaktním e-mailem. E-mail kontaktní osoby školy nemusí být stejný jako e-mail hosta na rezervaci.
- Zdrojem korespondence má být existující schránka Jindřichova domu. Dostupnost složek a skutečné ukládání zpráv z eM Clientu do serverové složky Odeslaná pošta se ověří v pilotu.

## Rozsah první verze

Jedna schránka, její Doručená a Odeslaná pošta, omezená počáteční historie, stránkovaná časová osa v detailu rezervace, vyhledávání nepřiřazených zpráv, ruční přiřazení a konzervativní pravidla pro automatické přiřazení. Přílohy se zobrazí jako informace o jejich existenci, originál zůstává dostupný ve schránce. Odpovědi se dál píšou v e-mailovém klientu. Kontextové návrhy a souhrny přes OpenAI API jsou navazující etapa.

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
| In-Reply-To nebo References navazuje na přiřazenou zprávu | Automaticky přiřadit při jediné shodě a bez rozporu v rozpoznaném termínu nebo dalších jednoznačných vodítkách. Pokud nelze v opakované komunikaci školy spolehlivě vyloučit nový pobyt, nabídnout návrh. Podobný předmět sám vazbu nezakládá. |
| Přesný e-mail kontaktní osoby | Použít protistranu podle směru zprávy. Automaticky přiřadit jen v konfigurovaném časovém okně při jedné relevantní rezervaci a bez rozporu. |
| Ručně ověřená školní doména | Automaticky přiřadit jen při jedné relevantní rezervaci a druhém vodítku, například odpovídajícím termínu. Domény běžných veřejných schránek se k automatickému přiřazování nepoužijí. |
| Více pobytů, přeposlání, rozporné údaje nebo žádná shoda | Zprávu předat do přehledu k ručnímu přiřazení. Zobrazit případné kandidáty a důvod návrhu. |

Vyhledávání kandidátů zohlední termíny, explicitní kontakty, ověřené domény a stav rezervace. Automaticky vyloučí zrušené a soft-deleted rezervace. Aktivní časové okno se vyhodnotí vůči datu zprávy, aby import starší korespondence neposílal zprávy do současného pobytu. Identitu školy propojit s existujícím záznamem hosta, pokud to jeho model umožňuje; jinak přidat minimální mapování ověřených kontaktů v kontextu korespondence. U přeposlané zprávy může citovaný odesílatel přispět k návrhu. Aplikace nebude z jednoho ručního přiřazení sama odvozovat pravidlo pro celou doménu.

### Navazující OpenAI API

1. Pro nejasnou zprávu aplikace nejprve vyhledá omezenou množinu kandidátů. Model dostane jen potřebný výřez zprávy a minimum údajů o kandidátech. Výstup obsahuje ID z nabídnuté množiny nebo žádnou shodu, důvod a citaci relevantní pasáže. Aplikace výstup ověří a nabídne k ručnímu potvrzení.
2. V detailu rezervace přidat souhrn na vyžádání. Uvést, co je potvrzené, co skupina nově navrhuje a kde čekáme na odpověď. Každý závěr odkázat na konkrétní zprávu. Nová zpráva nebo změna přiřazení označí uložený souhrn za neaktuální.
3. Pro výpadek modelu zůstává dostupná celá časová osa a ruční přiřazení. Text e-mailu se zpracovává jako externí vstup. Model nedostane akce k odeslání e-mailu, změně rezervace ani práci s fakturací. Před zapnutím se určí rozsah údajů posílaných do API a vynechají se přílohy a zbytečné osobní údaje.

## Rozhodnutí

| Datum | Rozhodnutí a důvod | Zdroj |
| --- | --- | --- |
| 2026-12-02 | První dodávka má umožnit prohlížení pošty u rezervace. Souhrny a pokročilé návrhy lze dodat po ověření dat. | Zadání |
| 2026-12-02 | Pilot načítá omezenou historii jedné schránky. Ruční oprava je dostupná od prvního dne. | Návrh k realizaci |
| 2026-12-02 | Text korespondence je přístupný v administraci. První verze pracuje s originálem příloh ve schránce. | Návrh k realizaci |

## Otevřené otázky před produkčním pilotem

- Jak se na serveru jmenuje Odeslaná pošta a ukládají do ní kopie oba eM Clienty? Z toho vyplyne konfigurace složek a skutečné pokrytí historie. Ověřit i to, zda do ní přichází kopie e-mailů z Resendu.
- Které školní adresy a domény lze považovat za ověřené a jak dlouhou historii do Cozy Checkoutu převzít? Pro technický pilot použít zvolený krátký interval a několik známých vláken. Před plošným importem stanovit politiku uchování kopií a jejich odstranění z aplikace.
- Pokud se objeví vlákna o více pobytech, ověřit, zda individuální přiřazení zpráv stačí, nebo je potřeba vícenásobná vazba. První verze dovolí rozdělit vlákno po zprávách.

## Postup realizace

- [x] Připravit datový model, indexy, kontext korespondence a testovací zprávy. Postavit časovou osu v existující sekci Komunikace a ruční přiřazení s testy oprávnění. Přehled nepřiřazených zpráv je součástí této etapy; automatické párování zůstává navazující prací.
- [ ] Přidat IMAP adaptér a Oban synchronizaci. Ověřit MIME, opakování, obnovu po chybě a nedestruktivní čtení na testovací schránce. Při implementaci ověřit dokumentaci vybraného IMAP klienta a použité verze Phoenix/LiveView.
- [ ] Přidat párovací pravidla a přehled nepřiřazených zpráv. Spustit pilot na známých vláknech nejdřív s ručním potvrzením návrhů, poté povolit jednoznačná pravidla. Zaznamenat chybné shody a podle nich upravit pravidla a testy.
- [ ] Doplnit provozní dokumentaci, výchozí rozsah importu, signalizaci chyb, obnovu synchronizace a postup vypnutí.
- [ ] Po pilotu rozhodnout o návrzích a souhrnech přes OpenAI API podle toho, kolik nejasných zpráv a dlouhých vláken reálně zbývá.

## Ověření a podmínky dokončení MVP

- Na známém školním pobytu sjednotit příchozí zprávu, odpověď z eM Clientu a další reakci. V detailu rezervace lze bez otevření eM Clientu přečíst jejich obsah a pořadí ověřit proti schránce.
- Ověřit stejný kontakt u dvou rezervací, nový ročník ve starém vlákně, vlastní školní doménu, veřejnou doménu, zprávu bez Message-ID, přeposlání a opravu chybné shody. Opakovaný import nesmí přepsat ruční rozhodnutí.
- Testovat přerušení před uložením kurzoru, opakování dávky, změnu UIDVALIDITY, kopii v druhé složce, kolizi Message-ID a poškozenou zprávu. Pokrýt malým počtem testů i chování se skutečně delší historií a ověřit, že počet databázových dotazů na stránku neroste s počtem položek.
- Testovat český a polský text, HTML-only zprávu, externí obrázek a přílohu. Ověřit nedostupnost obsahu i endpointů nepřihlášenému uživateli a zachování stavů stávající rozesílky.
- Použít testovací IMAP adaptér nebo izolovanou testovací schránku. Případná HTTP volání na model testovat přes Req.Test.

## Nasazení a předání

Nasadit aditivní databázovou migraci, zapnout funkci konfigurací a nejdřív importovat krátký rozsah. Provozní log obsahuje čas, složku, počty a kategorii chyby, bez textu zpráv a přihlašovacích údajů. Produkční kopie zpráv zahrnout do pravidel přístupu k zálohám a uchování. Vypnutím synchronizace lze zastavit další čtení schránky. Import sám nemění rezervace, účetní data ani stav e-mailů ve schránce.

### Průběh první etapy a předání (2026-12-02)

- Větev vychází z `origin/main` na `72da97498f63b6c0e793b147b05769abb724bfd9`. Plán převzat přímo z PR #173, protože v hlavní větvi ještě nebyl.
- Migrace `20261202160000_create_correspondence.exs` aditivně vytváří `correspondence_messages` a `correspondence_assignments` s UUID, časovými značkami, FK, indexy a unikátním přiřazením podle zprávy. Obsah a strukturované adresy jsou oddělené od ručního rozhodnutí; odpojení zachovává rozhodnutí s prázdným `booking_id`. Další ruční oprava aktualizuje poslední rozhodnutí, nejde o úplný audit všech historických změn.
- Kontext `CozyCheckout.Correspondence` poskytuje uložení lokální zprávy, stránkování po 20 položkách stabilně podle času a ID, načtení textu a ruční opravu přiřazení. Výpis jedním SQL dotazem nevybírá tělo zprávy; místní čas počítá PostgreSQL pro `Europe/Prague`. Otevření textu používá samostatný dotaz omezený na danou rezervaci. Tento postup proti N+1 schválil zadavatel.
- Detail rezervace obsahuje korespondenci v sekci Komunikace, původní historii odesílání a stavy zachovává odděleně. `/admin/correspondence` nabízí nepřiřazené zprávy a hledání podle adresy, předmětu a data `RRRR-MM-DD`. Rezervace se hledají podle jména či termínu s limitem 30 výsledků. Přesun i odpojení jsou dostupné u jednotlivé zprávy.
- K novému přiřazení jsou povolené jen nesmazané rezervace ve stavu `upcoming` a `active` s nesmazaným hostem. Dokončené (uzavřené), zrušené a smazané rezervace nejsou kandidáty; omezení kontroluje také kontext při zápisu. Dříve přiřazená korespondence zůstává čitelná i po dokončení rezervace.
- Text se vykresluje jako escapovaný prostý text; přílohy pouze jako informace. Obě stránky chrání existující admin PIN v routeru i při LiveView mountu. Zprávy se tímto PR neodesílají ani nenačítají ze schránky.
- Testovací data vznikají výhradně v SQL sandboxu testu `test/cozy_checkout_web/correspondence_live_test.exs` přes `create_message/1`; nejsou produkčním seedem. Test pokrývá přečtení obou směrů, přesun do druhé rezervace, odpojení a opětovné přiřazení, HTML escapování, odmítnutí nepovolených rezervací a přístupu bez PINu, stránkování a konstantní počet SQL dotazů pro 1 a 22 zpráv.
- Ověření: lokálně prošlo všech 10 testů v `correspondence_live_test.exs` a `guest_email_live_test.exs` na izolovaném PostgreSQL 17 (včetně aplikace migrací na čisté databázi). Použit Elixir 1.20.4 / OTP 29 dle `.tool-versions`. Prošla také projektová kontrola `MIX_ENV=test mix format --check-formatted` a `git diff --check`. Celou testovací sadu ponecháváme GitHub CI; její výsledek ověří zadavatel.
- Není třeba nová konfigurace ani přístup k produkční schránce. Před nasazením spustit migraci. IMAP, zdrojové výskyty, synchronizační kurzory, deduplikace a automatické párování nejsou součástí této etapy; pro ně zatím nepřidáváme nevyužívané tabulky ani předstírané údaje o synchronizaci.

Následuje IMAP adaptér a Oban synchronizace na izolované testovací schránce: MIME, omezený import, idempotence, obnova po chybě a respektování uloženého ručního rozhodnutí včetně odpojení. Poté konzervativní párovací pravidla a provozní pilot. Souhrny a návrhy přes OpenAI API zůstávají další etapou.
