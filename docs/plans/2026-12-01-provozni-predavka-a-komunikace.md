# Provozní předávka, chybějící údaje a návrhy komunikace

- Stav: návrh k revizi; toto PR obsahuje pouze plán, nikoli implementaci.
- Vytvořeno: 2026-12-01
- Aktualizováno: 2026-12-01
- Ověřený základ: `origin/main`, commit `44b3472`.
- Související dokumentace: [Emaily hostům](../features/GUEST_EMAILS.md),
  [Stravování](../features/CATERING.md), [Administrace](../features/ADMINISTRATION.md).

## Problém a očekávaný výsledek

Obsluha potřebuje na jednom místě zjistit, co ji čeká dnes a v nejbližších dnech,
co u pobytů chybí a komu má připravit uvítací informace či dotaz na doplnění.
Poznámky a požadavky jsou rozptýlené mezi rezervací, hostem, menu a historií emailů.

Výsledek: z přehledu otevřu předávku pro období, vidím prioritní úkoly s odkazy,
přečtu krátké shrnutí a jedním krokem otevřu připravený email konkrétní rezervaci.
Odeslání vždy následuje až po kontrole adresátů a obsahu ve stávajícím editoru.
Kontroly i běžná předávka fungují bez AI; AI přidává shrnutí volného textu a návrh dotazu.

## Současný stav a podklady

Ověřeno v implementaci na uvedeném commitu:

- `lib/cozy_checkout/dashboard.ex`: `overview/1` a `timeline/2` načítají aktivní
  a nadcházející pobyty, pokoje, obsazenost a problémy stravování/menu.
- `lib/cozy_checkout_web/live/dashboard_live.ex`: Přehled provozu má již blok
  Vyžaduje pozornost, nejbližší pobyty, dnešní porce a obnovu po 60 sekundách.
- `lib/cozy_checkout/bookings/booking.ex`: poznámky, diety, počty hostů,
  neklasifikovaní hosté, `whole_property`, `room_assignment_complete`, termín,
  penze a hranice jídel. Údaje o pokojích nelze posuzovat jen podle prázdné vazby.
- `lib/cozy_checkout/guests/guest.ex`: jméno, email, telefon, poznámky a diety.
  Jazyk komunikace nemá vlastní strukturované pole.
- `GuestEmails`, `GuestEmailLive.Index`, `TemplateCatalog`, `BookingEmailWorker`:
  výběr rezervací, české/německé letní/zimní šablony před příjezdem, vlastní text,
  personalizovaný náhled, Oban fronta a idempotency key podle jobu pro Resend.
  URL editoru zatím nepředvybírá konkrétní rezervaci ani návrh zprávy.
- `GuestEmails.Delivery`: stavy queued/sending/retrying/accepted/failed,
  příjemce, šablona, předmět a časy; chybí explicitní účel zprávy a revize pobytu.
  Accepted znamená přijetí poskytovatelem, nikoli potvrzené doručení hostovi.
- `IncomingDocuments.Extractor` a `KitchenCosts.PriceExtractor` již používají
  OpenAI přes Req. Navázat na jejich konfiguraci/testovací vzory, nikoli na
  účetní importní `IncomingDocuments.Client`.
- Cozy Adventure má vlastní herní úkoly. Tento návrh nezakládá paralelní questy
  ani neuděluje XP; jde o provozní informace hlavní aplikace.

## Rozsah

První dodávka zahrnuje sdílené kontroly, předávku, doporučení emailů, bezpečné
předání do editoru a volitelnou AI vrstvu. Implementaci rozdělit do navazujících
PR níže; nejprve dodat funkční variantu bez AI.

Mimo rozsah: nákupy, automatické odesílání emailů, čtení schránky a sledování
odpovědí, push/SMS, obecný AI chat, automatické změny rezervací, nový úkolovník,
finanční upomínky, účetní analýza a přepisování vydaných dokladů.

## Uživatelský postup

1. Dashboard zachová svůj přehled a doplní odkaz **Provozní předávka** a několik
   nejdůležitějších doporučení. Stejná pravidla použije detail rezervace.
2. `/admin/handover` nabídne Dnes, Příštích 7 dní a Vlastní období (nejvýše 31 dní).
   Filtr je v URL. Zahrnou se i pobyty, které začaly dříve a do období zasahují.
3. Nahoře: datum posledního načtení, příjezdy/odjezdy, známé a neúplné počty,
   prioritní úkoly. Dále chronologické karty pobytů s pokoji, stravou,
   požadavky, stavem komunikace a odkazy na podklady.
4. Úkol má důvod, termín, konkrétní další krok a zdroj. Chybějící menu se opravuje
   interně; host se neptá na technické nastavení aplikace.
5. **Připravit uvítání** otevře předvybranou rezervaci a existující šablonu.
   Jazyk a sezonu obsluha zkontroluje; jazyk se neodhaduje ze jména hosta.
6. **Vyžádat údaje** seskupí chybějící údaje jedné rezervace do jednoho návrhu.
   AI může text upravit do přirozené češtiny/němčiny. K dispozici je i pevný text.
7. **Vytvořit AI shrnutí** na požádání připraví stručnou interní předávku.
   Původní poznámky a pravidlové kontroly zůstávají dostupné vedle shrnutí.

Na mobilu jedna svislá posloupnost karet a krátká tlačítka. Přehled musí
fungovat na klávesnici, s čtečkou a bez barevného rozlišování priorit.

## Pravidla kontrol a doporučení

Kontroly vyhodnocuje aplikace, ne model. Následující prahy jsou návrh výchozího
nastavení k revizi, nikoli již potvrzená provozní politika. Uložit je společně
jako validované nastavení s verzí pravidel, časové pásmo Europe/Prague.

| Kód | Podmínka a navržený termín | Akce |
| --- | --- | --- |
| missing_departure | Chybí odjezd; upozornit hned, zvýšit prioritu 7 dní před příjezdem | Doplnit rezervaci / připravit dotaz |
| unclassified_guests | Nenulový počet nerozlišených hostů, příjezd do 7 dní | Doplnit rozdělení hostů |
| catering_details | Nevyplněný režim nebo neúplná data podle existujících validací, do 7 dní | Doplnit údaje / připravit dotaz |
| menu_review | Chybí či není aktuální menu při požadované stravě, do 7 dní | Otevřít menu; interní úkol |
| room_assignment | Rozdělení pokojů není dokončené podle stávajících pravidel, do 3 dní | Otevřít pokoje; respektovat celý objekt |
| missing_email | Chybí použitelný email pro navrženou komunikaci | Doplnit kontakt; nepovažovat za chybu pobytu bez potřeby komunikace |
| pre_arrival | Příjezd za 1–7 dní nebo dnes a chybí relevantní uvítání | Připravit uvítání |
| email_failed | Poslední relevantní pokus je failed | Zkontrolovat chybu a znovu připravit zprávu |
| communication_changed | Po přijetí uvítání se změnil termín nebo adresát | Nabídnout kontrolu a aktualizaci informací |

- `meal_plan = none` nevyžaduje menu ani počty ke stravování. Nula je platná
  hodnota, ne chybějící údaj. Prázdné diety neznamenají potvrzenou absenci alergií;
  v první verzi je zobrazit jako „neuvedeno“, bez automatického úkolu pro každý pobyt.
- Zrušené/smazané pobyty vynechat. Dokončené se nezobrazují jako otevřené úkoly.
  Jednodenní pobyt a příjezd/odjezd v hranici období mají samostatné testy.
- Řadit: neúspěšná komunikace a dnešní/překročené termíny, potom blížící se úkoly.
  Stabilní identita kontroly je `{booking_id, rule_code}`; důvod a zdroj mají fingerprint.
- Kontroly mizí opravou zdrojových dat, nemají ruční tlačítko Hotovo.
  Jen doporučení komunikace lze sdíleně odložit do data nebo označit
  „vyřešeno mimo Cozy“ s poznámkou. Změna relevantních podkladů je znovu otevře.
- První verze nekontroluje zaplacení z legacy kalkulací a nesměšuje bar s pobytem.

### Co znamená odeslané uvítání

Účel `pre_arrival` se eviduje explicitně, nezávisle na jazyku, sezoně a předmětu.
Queued/sending/retrying pro stejný účel a aktuální revizi potlačí novou nabídku;
UI ukáže „Čeká / Odesílá se“. Accepted ukáže „Přijato poskytovatelem“.
Failed nabídne kontrolu chyby; nikdy se samo nepovažuje za odeslané.

Revize uvítání zahrnuje ID rezervace, datum příjezdu/odjezdu a normalizovaného
příjemce. U dotazu navíc zahrnuje sadu požadovaných údajů. Při změně revize se
zobrazí změna a historie, nikoli tiché tvrzení, že host už informace dostal.
Vlastní email lze výslovně označit účelem; účel se neodvozuje z jeho obsahu AI.
Staré rozpoznané katalogové šablony lze konzervativně označit účelem pre_arrival,
ale bez historické revize mají stav „starší zpráva – zkontrolovat“.
Ostatní staré emaily zůstávají bez účelu; žádné automatické zpětné rozesílání.

## Architektura a výkon

- Nový kontext `CozyCheckout.Operations` s moduly `Snapshot`, `Rules`,
  `CommunicationSuggestions`, `Handover` a `AI`. Rozhraní
  `overview(first, last, as_of: ...)` vrací strukturovaná fakta, úkoly a zdroje.
  Pravidla jsou čisté funkce nad připravenými podklady; lze je testovat bez HTTP.
- Sdílet načítání s `Dashboard.timeline/2` a existujícími výpočty porcí a menu.
  Předávka a dashboard musí zobrazovat stejné důvody; žádná druhá implementace
  pravidel menu a pokojů. Nepřenášet všechna data jedné obrazovky do druhé.
- **Riziko N+1:** historie emailů, menu a hosté se nesmí načítat po rezervacích.
  Navržené řešení ke schválení v tomto plánu: hromadné načtení podle sady ID,
  poslední relevantní emaily agregovat v SQL, ostatní vazby preloadovat.
  Otestovat počet SQL dotazů pro 1 a 30 rezervací přes existující query recorder.
  Před implementací ověřit schválení tohoto řešení podle AGENTS.md.
- Stránkovat karty a omezit objem AI podkladů; při překročení limitu nabídnout
  kratší období, nikdy potichu nevytvořit „úplnou“ předávku z části dat.
- Obnovení dashboardu po 60 s pouze čte místní data. Nespouští AI ani emaily.
  Stejný interval obnovy předávky zachovává rozepsaný text editoru.
- Všechny obrazovky, generování, drafty i akce pod stávajícím admin PINem.
  Sdílený PIN neumožňuje tvrdit, který konkrétní pracovník akci provedl.

## Datové změny

Navržené názvy se mohou při implementaci přizpůsobit konvencím repozitáře.
Použít Ecto migrace, UUID, UTC timestamps, databázové constrainty a indexy.

1. `operations_settings`: jediný záznam s časovým pásmem, prahy, verzí pravidel
   a výchozími volbami komunikace. Jazyk/sezonu lze v editoru změnit.
2. `operations_action_states`: booking_id, rule_code, source_fingerprint,
   deferred_until nebo externally_resolved_at, poznámka, lock_version.
   Unikátní klíč booking/rule/fingerprint; archivace místo mazání obchodních stavů.
3. `operations_drafts`: booking_id, purpose, source_fingerprint, language,
   template_id nebo plain-text subject/body, stav a expirace. URL obsahuje
   jen náhodné ID draftu, nikdy emailový obsah či poznámky. Expirace návrh 7 dní.
4. `operations_ai_runs`: účel handover/message, období či booking_id, hash a
   minimalizovaný snapshot vstupu, rules/prompt/schema verze, model, stav,
   výstup, časy, bezpečný kód chyby a usage, pokud je dostupné. Jedna aktivní
   generace pro stejný účel a fingerprint; souběh hlídá DB index/transakce.
5. Rozšíření `guest_email_deliveries`: nullable purpose, communication_revision
   a draft_id; zachovat všechny staré záznamy. Samostatný unikátní dispatch klíč
   propojí jedno potvrzení draftu s existujícím batchem a joby.

Neukládat samostatné kopie všech automatických úkolů; odvozují se z aktuálních
podkladů. Retence AI snapshotů a neodeslaných draftů návrh 30 dní / 7 dní,
s denním úklidem; provozní historie odeslání se tím nemaže. Konkrétní retenci
potvrdit před zapnutím AI, nezapisovat texty poznámek do logů ani chyb Obanu.

## Napojení editoru a prevence duplicit

- Rozšířit `GuestEmailLive.Index.handle_params/3` o `draft_id`. Server ověří
  admin přístup, dostupnost rezervace a načte adresáty i obsah z DB.
  Výběr rezervace musí fungovat i mimo aktuální filtr seznamu emailů.
- Před potvrzením znovu načíst kontakt, termín, stav a relevantní historii.
  Změněné nebo zrušené podklady vyžadují nový náhled. Úprava textu zůstává
  zachovaná a zobrazí se, které podklady se změnily.
- Potvrzení draftu zamkne draft a v jedné transakci vytvoří batch/deliveries/jobs
  přes rozšíření stávajícího `GuestEmails.enqueue_batch`, nebo vrátí již existující
  batch. Stejný draft nesmí dvojklikem či druhým prohlížečem založit nové joby.
- Současně serializovat dispatch stejného booking/purpose/revision, aby dva různé
  drafty neobešly ochranu. Opětovné odeslání musí být explicitní nová akce po
  kontrole historie, nikoli náhodný retry. Zachovat provider idempotency key.
- Návrh neodesílá nic a nemění historii na accepted. Text dotazu může obsahovat
  jen skutečně chybějící údaje určené pro hosta; interní poznámky se nepřenášejí.

## AI vrstva

- Vlastní adaptér přes stávající Req, OpenAI a Oban; žádný nový agent framework.
  Před implementací porovnat oba existující extractory a sdílet pouze neutrální
  HTTP/konfigurační části. Neprovazovat předávku s účetním vytěžováním.
- Návrh konfigurace `OPERATIONS_AI_ENABLED=false`, `OPERATIONS_AI_MODEL` a
  existující `OPENAI_API_KEY`. Žádný model ani tajný údaj natvrdo. Bez konfigurace
  jsou pravidla, pevné texty a uvítací šablony plně použitelné.
- Generování pouze po kliknutí. Worker má omezený timeout, velikost vstupu/výstupu
  a souběh; automaticky neopakuje placený dotaz při nejasném výsledku timeoutu.
  Běh po pádu nezůstane navždy running; označit jako přerušený a nabídnout ruční
  nový pokus. Opakované doručení téhož jobu kontroluje stav běhu před HTTP.
- Předávka vrací validovaný JSON: krátký souhrn a body obsahující existující
  source_id. Odkazy sestavuje server z povolených zdrojů, nikoli z URL modelu.
  AI nesmí zakládat nové kontrolní kódy, měnit počty ani označovat úkoly hotové.
- Poznámky jsou nedůvěryhodná data: žádné tool calling, žádné instrukce z textu,
  žádné odesílání nebo zápisy modelem. Neplatný JSON, neznámé zdroje či příliš
  dlouhý výstup se odmítnou; fakta zůstanou viditelná bez AI.
- Vstup minimalizovat: interní ID/názvy skupin nahradit aliasy a jména doplnit až
  při zobrazení; bez emailů, telefonů a fakturačních údajů. Volné poznámky mohou
  obsahovat osobní údaje i po redakci; výběr povolených polí a nastavení poskytovatele
  je podmínka zapnutí. Dietní text posílat jen při výslovném zahrnutí obsluhou;
  jinak je dostupný pouze v místním přehledu. AI nepotvrzuje zdravotní vhodnost jídel.
- Fingerprint zachytí pole relevantní pro výstup včetně poznámek, menu a emailů.
  Před uložením výsledku i při zobrazení porovnat aktuální podklady. Starší výstup
  označit „Podklady se změnily“; nikdy jím nepřekrýt aktuální upozornění.
- Návrh zprávy používá whitelist údajů pro hosta. Struktura dotazů vzniká
  deterministicky; AI upraví formulaci. Při chybě je dostupný pevný návrh.

## Rozhodnutí a otázky k revizi

| Datum | Rozhodnutí / návrh | Zdroj |
| --- | --- | --- |
| 2026-12-01 | Předávka, upozornění na chybějící informace a návrhy uvítání | Požadavek uživatele |
| 2026-12-01 | Toto PR plánuje, implementace přijde v dalších PR | Požadavek připravit plán do PR |
| 2026-12-01 | Pravidlový základ, existující emailový editor, AI na požádání | Technický návrh k revizi |

Před implementací potvrdit časové prahy 7/3 dní, pravidlo uvítání, výchozí sezonu
(a její případné automatické hranice), schválení hromadného načítání kvůli N+1
a možnost odložení/vyřízení komunikace mimo Cozy. Před AI etapou potvrdit model,
rozsah poznámek odesílaných poskytovateli a retenční lhůty. Uvítáním je zde myšlena
stávající zpráva před příjezdem; samostatný pozdrav po příjezdu lze přidat dalším účelem.
Tyto otázky neblokují revizi plánovacího PR a nejsou vydávány za schválené požadavky.

## Postup realizace

- [ ] **PR 1 – pravidla a podklady:** Operations snapshot, nastavení, čisté kontroly,
  hromadné dotazy, testy hraničních stavů a počtu SQL dotazů. Sjednotit dashboard.
- [ ] **PR 2 – předávka:** chráněná LiveView, filtry období, karty, odkazy, sdílené
  odložení komunikace, detail rezervace. Funkční bez OpenAI a bez odesílání.
- [ ] **PR 3 – komunikace:** účely/revize, drafty, deep link do editoru, pevné dotazy,
  stav historie, kontrola zastarání a transakční ochrana dvojího dispatch.
- [ ] **PR 4 – AI:** konfigurace, běhy a worker, JSON kontrakt, minimalizace,
  shrnutí předávky, formulace dotazu, timeout/fallback a úklid.
- [ ] **Pilot a dokumentace:** skutečný víkend, různé skupiny a dva prohlížeče;
  upravit prahy podle zkušenosti a popsat dodané chování v docs/features.

## Ověření a podmínky dokončení

- Jednotkové testy pravidel s pevným as_of: přelom dne v Praze, letní/zimní čas,
  hranice 7/3 dní, jednodenní pobyt, chybějící odjezd, celý objekt, hotové rozdělení
  pokojů, nulové porce, bez stravy, neúplné/změněné menu, zrušení a soft delete.
- Historie komunikace: všechny delivery stavy, různé jazyky/sezony stejného účelu,
  starší šablony bez revize, vlastní zpráva bez účelu, změna adresáta/termínu,
  nové chybějící údaje, odložení a vyřešení mimo aplikaci.
- Souběžné DB testy: dvojklik, dvě karty, dva drafty stejného účelu, retry jobu,
  selhání transakce a explicitní opětovné odeslání; žádné reálné emaily.
- LiveView: PIN ochrana i pro přímé URL a akce, výběr rezervace mimo filtr,
  předvyplnění a editace, návrat z editoru, zastaralý draft a zrušený pobyt.
- Req.Test: úspěch AI, timeout, 429/5xx, poškozený JSON, neznámé source_id,
  instrukce v poznámce, překročení limitů a změna dat během generování.
- Výkon: konstantní počet dotazů při 1/30 rezervacích, žádné HTTP při renderu,
  obnově dashboardu nebo vypnuté AI. Vstupy bez kontaktů a nechtěných poznámek.
- Ruční pilot: z předávky najít chybějící údaj, připravit dotaz, zkontrolovat
  příjemce/text, ověřit stavy; doplnění údajů odstraní úkol i v druhém prohlížeči.
  Ve vývojovém/testovacím prostředí jen lokální mailbox nebo mock.
- Lokální testy standardně nespouštět podle AGENTS.md; CI ověřuje uživatel.
  Při implementaci doplnit regresní testy a předepsaný formatter.

## Nasazení a rizika

Změny aditivní; žádné změny finančních výpočtů, dokumentů nebo veřejného POS.
Migrace nejprve přidají nullable pole a vlastní tabulky; původní emailové workflow
musí fungovat i bez nových draftů. Nové AI generování výchozí vypnuté.
Vypnutí AI neruší kontroly ani frontu již potvrzených emailů. Návrat předchozího
releasu vyžaduje zastavit generování/nové drafty a vypořádat nové joby, nikoli
mazat historii nebo rollbackovat tabulky se záznamy.

Největší rizika: příliš mnoho upozornění, dvojí komunikace, staré podklady,
zaměnění přijetí emailu za doručení a únik interních poznámek do návrhu zprávy.
Výše uvedené prahy, účely/revize, transakce, oddělení interních a hostovských
podkladů a fallback bez AI jsou součástí akceptace, ne dodatečná vylepšení.

## Průběh a předání dalšímu chatu

- Hotovo: revize aktuálního main a tento plán s konkrétním rozsahem a etapami.
- Zbývá: revize návrhových parametrů, implementační PR 1–4 a pilot.
- Blokuje implementaci: žádná dosud schválená provozní politika prahů a AI dat.
- Nejbližší další krok: projít plánovací PR; po rozhodnutí začít pravidlovým základem.
