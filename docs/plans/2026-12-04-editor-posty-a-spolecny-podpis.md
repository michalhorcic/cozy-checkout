# Jednoduchý editor pošty a společný podpis

- Stav: implementováno; automatické testy a browser scénáře čekají na ověření zadavatelem v GitHub CI.
- Vytvořeno: 04.12. 2026
- Aktualizováno: 04.12. 2026
- Podklad implementace: aktuální `origin/main`, commit `42ef702` (včetně oprav mazání #190).
- Související dokumentace: [Poštovní schránka](../integrations/MAILBOX_SYNC.md).

## Problém a očekávaný výsledek

Při psaní odpovědi nebo nového emailu v poštovní schránce potřebuje obsluha
zvýraznit důležité údaje, vložit odrážky a odkaz. Dnes může zadat pouze prostý text.
Podpis se ukládá s konkrétním konceptem, ale aplikace nemá společný výchozí podpis.

Výsledkem má být jednoduchý vizuální editor těla zprávy a podpisu. Jeden společný
podpis pro celou instalaci Cozy Checkout se bude ukládat v databázi a předvyplní
nové koncepty. Formátování zůstane zachované po otevření konceptu, v doručeném
emailu i v místní historii vlastních zpráv.

## Rozsah

Zahrnuto:

- Nové zprávy a odpovědi ve stávající poštovní schránce, globálně i u rezervace.
- Tučné písmo, kurzíva, odrážky, odkaz, odstranění formátování; odstavce,
  zalomení řádků a běžné zpět/znovu. Stejné možnosti pro tělo i podpis.
- Uložení jednoho společného podpisu a jeho kopie v jednotlivých konceptech.
- HTML i textová varianta odeslaného emailu, náhled a místní historie.
- Zachování šablon odpovědí, AI návrhů, ochrany konceptů a spolehlivého odesílání.

Mimo rozsah:

- Uvítací/předpříjezdové a hromadné emaily hostům: `GuestEmailLive`, `GuestEmails`,
  `TemplateCatalog`, `BookingEmailWorker` a jejich transport zůstávají beze změny.
- Úpravy fakturačních emailů, příloh a vydaných dokumentů.
- Fonty, velikosti a barvy písma, nadpisy, tabulky, obrázky, přílohy v editoru,
  editace zdrojového HTML, individuální podpisy a více podpisových profilů.
- Formátované zobrazování cizí příchozí pošty a zpětné stahování historického HTML.
- Společné psaní v reálném čase; zůstává současný optimistický zámek.

## Současný stav a podklady

Ověřeno v kódu:

| Oblast | Implementace a dopad |
| --- | --- |
| Editor | `lib/cozy_checkout_web/live/reply_draft_component.ex`: textová pole těla a podpisu, automatické ukládání, obnova formuláře, šablony, AI, historie a odeslání. |
| Koncept | `correspondence/draft.ex`, `drafts.ex`: `body`, `signature`, `lock_version`; nová zpráva i odpověď vznikají bez společného podpisu. |
| MIME | `correspondence/reply_content.ex`: spojení těla s podpisem a kódování pouze do `text/plain`. |
| Odeslání | `correspondence/outbox.ex`, `outgoing.ex`, `smtp.ex`, `sent_copies.ex`: zmrazený obsah a MIME `raw`, explicitní opakování, SMTP a IMAP kopie. |
| Import | `correspondence/mime.ex`, `sync.ex`: přednost textové části; HTML se převádí na text. Otisk zahrnuje původní MIME strukturu i obsah. |
| Čtení | `Correspondence.get_body!/2`, `CorrespondenceComponent`: načítání těla na vyžádání a escapovaný prostý text. Historie odpovědí také zobrazuje text. |
| AI | `reply_suggestions.ex`: převzetí návrhu ukládá pouze `body`, kontroluje verzi konceptu. |
| Závislosti | `assets/package.json` je prázdný; není zaveden rich text editor ani serverový HTML sanitizer. |

Cesty `correspondence/...` v tabulce patří pod `lib/cozy_checkout/`.
Relevantní testy jsou `correspondence_drafts_test.exs`, `correspondence_outbox_test.exs`,
`correspondence_sent_copies_test.exs`, `correspondence_mime_test.exs`,
`correspondence_reply_suggestions_test.exs`, `correspondence_sync_test.exs`
a webové `correspondence_live_test.exs`, `conversation_live_test.exs`.

## Navržené řešení

### 1. Uživatelský postup a společný podpis

V záhlaví poštovní schránky přidat nenápadnou akci **Společný podpis**.
Otevře nastavení s týmž jednoduchým editorem, náhledem a explicitním tlačítkem
**Uložit podpis**. Vysvětlit, že nastavení platí pro celou aplikaci a nové koncepty.
Přístup je pouze přes stávající admin PIN; žádné nové účty ani veřejný endpoint.
Nastavení bude dostupné i při vypnutém SMTP.

Při prvním vytvoření konceptu nové zprávy nebo odpovědi se společný podpis
zkopíruje do konceptu. Při znovuotevření existujícího konceptu se použije jeho
uložený podpis. Změna společného nastavení nebude zasahovat do existujících
konceptů, odeslaných zpráv ani položek čekajících ve frontě.

V konceptu zůstane samostatné pole podpisu; lze ho upravit nebo vyprázdnit jen
pro daný email. Akce **Použít společný podpis** po potvrzení nahradí pouze podpis
aktuální uloženou hodnotou. Běžné uložení konceptu společný podpis nemění.
Prázdný společný podpis je platný; výchozí stav bude prázdný, bez odvozování
z náhodného starého konceptu. Staré koncepty si ponechají své podpisy.

Nastavení podpisu chránit optimistickým zámkem. Při souběžné editaci zobrazit
konflikt, zachovat místní obsah ke zkopírování a nabídnout znovunačtení.

### 2. Editor a synchronizace s LiveView

Navržená knihovna je open-source jádro Tiptap pro obyčejný JavaScript, bez Reactu,
cloudové služby či placených funkcí. Použít jen potřebná rozšíření; neaktivovat
celou nabídku StarterKit. Před implementací ověřit konkrétní kompatibilní verzi,
licenci a sestavení v existujícím esbuild/Docker procesu a uzamknout závislosti.

Sdílená HEEx komponenta a hook v `assets/js/hooks/`, importovaný přes `app.js`,
obslouží tělo, podpis v konceptu i nastavení společného podpisu. Každá instance
má vlastní stabilní ID a popisek. Lišta má přístupné názvy, stav aktivních voleb,
klávesové ovládání, Ctrl/Cmd+B a Ctrl/Cmd+I; čitelné zobrazení také na mobilu.
Tlačítka formátování nesmějí odesílat formulář a musí zachovat výběr textu.

Editor vlastní jen svůj DOM s `phx-update="ignore"`. Hodnoty pro formulář jsou
v pojmenovaných vstupech mimo ignorovanou oblast. Hook při změně ihned aktualizuje
hodnotu a vyvolá formulářovou událost; případný debounce patří až odesílání změn.
Odeslat/Uložit/Převzít AI musí vždy zahrnout poslední znak i poslední formátovací
operaci, i když ještě nedoběhlo automatické uložení.

Běžné potvrzení uložení nesmí znovu nastavovat obsah editoru ani resetovat kurzor,
výběr a undo. Serverové nahrazení obsahu používat jen při výslovné akci
(šablona, převzetí AI, společný podpis, změna konceptu), s identitou konceptu
a verzí. Staré potvrzení nesmí přepsat novější místní úpravy. Při konfliktu
ponechat obsah k dispozici a zakázat odeslání, stejně jako dnes.

Obnova formuláře po výpadku musí zahrnout HTML obou editorů; prověřit také
remount, zavření, navigaci mezi vlákny a zničení hooku včetně listenerů.
Označení **Uloženo** znamená potvrzení serverem, nikoli pouze změnu v prohlížeči.

### 3. Datový model a jediný zdroj obsahu

Navržená Ecto migrace:

| Tabulka | Změna |
| --- | --- |
| `correspondence_settings` (nová) | UUID, `scope` pevně `global`, `signature_html`, odvozený `signature_text`, `lock_version`, timestamps. CHECK `scope = 'global'` a UNIQUE `scope` zajistí nejvýše jeden řádek; migrace vloží prázdné nastavení. |
| `correspondence_drafts` | Nullable `body_html`, `signature_html`; stávající `body` a `signature` zůstanou jako textové odvozeniny a pro kompatibilitu. |
| `correspondence_outbox` | Nullable `html_body` pro celou zprávu včetně podpisu; `body` zůstane odpovídající textovou variantou. MIME `raw` zůstává neměnnou autoritou pro transport. |
| `correspondence_messages` | Nullable `html_body`, pouze pro ověřené vlastní zprávy z nového editoru. |

U nového formátovaného obsahu je autoritou serverem očištěné HTML; text se z něj
odvodí na serveru. Klient nemůže nezávisle určit rozdílné textové a HTML tělo.
`NULL` HTML znamená starší textový záznam, prázdné HTML znamená záměrně prázdný
obsah. Starý text se při editaci převede escapováním a zachováním odstavců;
řetězec `<strong>` napsaný ve starém textu nesmí začít fungovat jako značka.
Historické koncepty není nutné hromadně přepisovat.

Kontext `Correspondence.Settings` zajistí čtení a ukládání společného podpisu;
`Drafts` zajistí jeho kopii při vytvoření konceptu a výslovném nahrazení.
Společná vrstva například `Correspondence.RichText` zajistí sanitizaci,
normalizaci, převod na text a kontrolu prázdnosti. Stejná pravidla použít při
ukládání, odesílání i zobrazování, nikoli několik rozdílných převodníků.

### 4. HTML, odkazy a vkládání obsahu

Povolené HTML omezit na `p`, `br`, `strong`, `em`, `ul`, `li`, `a`.
Varianty `b`/`i` normalizovat. Odkazy povolit pro `https`, `http`, `mailto`;
kontrolovat je po dekódování entit a odmítnout skryté řídicí znaky a nebezpečná
schémata. Nepovolit uživatelské styly, třídy, handlery událostí, obrázky, iframe,
SVG, skripty ani jiné aktivní prvky. Odkazy se nikdy nenačítají na serveru.

Pro server zvolit udržovanou knihovnu s HTML parserem a vlastní striktní politikou;
ověřit její oficiální dokumentaci, kompatibilitu a licenci. Dosavadní regexový
převod cizího HTML na text není sanitizer pro renderování HTML. Volba knihovny
je technický krok první etapy, nikoli důvod psát vlastní parser.

Vložení z Wordu/webu odstraní cizí styly; podporované jednoduché formátování
zachová. Nezávisle na chování klienta je serverová sanitizace povinná.
Vykreslit jako bezpečné HTML lze jen výstup této vrstvy. Příchozí zprávy se
nadále escapují a zobrazují jako text.

Textová varianta zachová odstavce, řádky, odrážky a cíle odkazů, například
`Informace (https://...)`. Zachovat současné textové limity těla 100 000 znaků
a podpisu 4 000 znaků; navíc zavést limity vstupního HTML v bytech (navrženo
400 000 pro tělo a 32 000 pro podpis) ještě před parsováním. Ověřit i hloubku
a složitost vstupu. `<p><br></p>` není neprázdná zpráva a samotný podpis
nenahrazuje povinné tělo.

### 5. Šablony, AI a odesílání

Šablony odpovědí a AI budou dál vracet prostý text. Při převzetí jej bezpečně
převést do editoru; nahradit jen tělo, podpis zachovat. Zachovat potvrzení nahrazení
a kontrolu verze AI návrhu. Všechny cesty zapisující `body` musí aktualizovat
HTML i text společně, aby nikdy nezůstalo staré HTML pod novým textem.
AI nepřidává společný podpis a při převzetí se podpis nezdvojuje.

Kontrolu nevyplněných `{{proměnných}}` provést nad normalizovaným obsahem těla,
podpisu i předmětu, včetně placeholderu rozděleného formátovacími značkami.
Výslovné použití společného podpisu i serverové změny těla musí zahrnout dosud
nepotvrzené formulářové hodnoty a respektovat zámek konceptu.

`ReplyContent.build/4` vytvoří `multipart/alternative`: nejprve `text/plain`,
pak `text/html`, obojí UTF-8. HTML bude mít jednoduchý emailový obal s čitelným
písmem; případné pevné inline styly generuje server. Tělo a podpis spojit jen
jednou. Náhled před odesláním vychází ze stejného sanitizovaného obsahu.

`Outbox.freeze` v jedné transakci uloží obsah, HTML snapshot a výsledné MIME.
SMTP, retry a IMAP APPEND vždy používají stejné uložené `raw`; nikdy znovu
nesestavují zprávu z aktuálního konceptu či společného podpisu. Zachovat ochranu
proti dvojímu odeslání, stavy nejistého výsledku, hlavičky vláken a párování kopií.
Staré položky fronty včetně jejich `raw` se vůbec nepřepisují.

### 6. Zobrazení vlastních zpráv a výkon

HTML do `correspondence_messages` přenést z uloženého outbox snapshotu pouze při
lokální materializaci nebo při propojení IMAP kopie ověřené současně Message-ID
a přesným obsahovým otiskem. Samotné `direction = outgoing`, shoda textu nebo
Message-ID nestačí. Cizí či externě odeslané zprávy nemají touto cestou získat
důvěryhodné HTML.

Neměnit algoritmus `MIME.decode` pro obsahový otisk ani normalizovat původní MIME
před jeho výpočtem. Příchozí HTML se neukládá nově; textový import zůstává stejný.
Import ověřené kopie nesmí smazat HTML dříve uložené lokální zprávy.

Pro čtečku přidat helper vracející text a případné bezpečné HTML při dosavadním
načtení těla na vyžádání; neporušit jiné volající `get_body!/2`, kteří očekávají
řetězec. Upravit globální i rezervační čtečku a historii odpovědí v editoru.
Staré zprávy budou mít textový fallback.

Není potřeba zavádět N+1 dotazy: společný podpis se načítá při vytvoření konceptu,
otevření nastavení nebo výslovném použití; HTML historie se vybere stávajícím
dotazem historie. Těla ani podpis se nenačítají pro každý řádek seznamu vláken.
Při implementaci ověřit zachování tohoto chování. Případný objevený N+1 problém
výslovně popsat a jeho efektivnější řešení předložit ke schválení podle AGENTS.md.

## Rozhodnutí a otázky

| Datum | Rozhodnutí | Zdroj / stav |
| --- | --- | --- |
| 04.12. 2026 | Jednoduchý editor pouze pro stávající poštovní schránku; uvítací emaily mimo rozsah. | Výslovný požadavek zadavatele. |
| 04.12. 2026 | Jeden trvale uložený podpis pro celé Cozy Checkout, také s formátováním. | Výslovný požadavek zadavatele. |
| 04.12. 2026 | Kopie podpisu v konceptu, bez zpětných změn; individuální úprava platí jen pro danou zprávu. | Návrh tohoto plánu. |
| 04.12. 2026 | Omezený Tiptap, sanitizované HTML jako autorita, serverem odvozený text. | Technický návrh; konkrétní verze a sanitizer ověřit v první etapě. |
| 04.12. 2026 | Formátovaně zobrazovat pouze ověřené vlastní zprávy; cizí pošta nadále textově. | Návrh omezení rozsahu a bezpečného zobrazení. |

Nejsou známy blokující obchodní otázky. Konkrétní znění podpisu obsluha zadá
v nastavení po nasazení; není součástí migrace ani tohoto PR.

## Postup realizace

1. [x] Ověřit verze Tiptap a vybraného serverového sanitizeru, balíčkování assetů
   a doporučený postup pro aktuální LiveView přes Context7/oficiální dokumentaci.
2. [x] Implementovat a otestovat společnou vrstvu RichText a aditivní migraci,
   schémata, kontext nastavení a snapshot podpisu v `Drafts`.
3. [x] Přidat sdílený editor, ukládání společného podpisu a akci jeho použití;
   zapojit formulář, obnovu spojení, konflikty, šablony a převzetí AI.
4. [x] Zapojit náhled, multipart MIME a neměnné snapshoty do outboxu; zachovat
   transport, retry, materializaci a přesné párování odeslané kopie.
5. [x] Doplnit bezpečné zobrazení vlastního HTML v obou čtečkách a historii,
   textový fallback a regresní testy.
6. [x] Ověřit sestavení assetů, formátování a kompilaci; doplnit skutečné browser
   scénáře do CI. Aktualizovat `MAILBOX_SYNC.md` a stav plánu. Lokální testy ani
   ruční browser scénáře se nespouštěly; výsledky CI ověří zadavatel.

Odhad pro jednoho vývojáře: přibližně **3–4 pracovní dny**, včetně společného
podpisu, testů a doladění LiveView synchronizace. Jde o orientační odhad;
hlavní nejistota je obnova a synchronizace editoru, nikoli samotná lišta.

## Ověření a podmínky dokončení

- RichText: povolené značky, vložení z webu, škodlivé atributy a URL včetně entit,
  escapování starého textu, limity, prázdný obsah, text odrážek a cílů odkazů,
  placeholder rozdělený značkami. Sanitizace je stabilní při opakovaném použití.
- Podpis: jediný globální řádek i při souběhu, uložení a konflikt, prázdná hodnota,
  přežití reloadu/restartu; nová odpověď i nová zpráva dostanou stejnou kopii.
  Starší koncept a jeho ruční úprava se změnou nastavení nepřepíší.
- Koncept: zavření/znovuotevření, poslední změna těsně před Uložit/Odeslat,
  dvě otevřená okna, šablona, AI a podpis bez ztráty nebo zdvojení obsahu;
  starý text se při přechodu nezmění na aktivní HTML.
- MIME/outbox: dekódovat obě části a ověřit jejich významovou shodu; jeden podpis,
  správné hlavičky a přesně stejný `raw` při opakování a IMAP APPEND. Změna
  společného podpisu po zařazení do fronty nemá žádný účinek na zprávu.
- Import/historie: lokální odpověď i ověřená kopie zachovají formátování;
  opakovaný import nevytvoří duplicitu. Kolize Message-ID a jiný obsah se nepropojí;
  změna pouze HTML mění otisk. Staré otisky a fronta se nepřepočítávají.
- Oprávnění: nastavení, změny konceptu i čtení zpráv vyžadují současný admin PIN;
  globální a rezervační scope zůstávají zachované. Bez změny veřejného POS.
- Skutečný prohlížeč: kurzor, výběr, undo, dva editory, klávesnice, mobil,
  vložení obsahu, výpadek/reconnect/remount a starší potvrzení po nové editaci.
  Serverové LiveView testy samy neověří DOM a chování Tiptap.
- Přehledy nemají nové dotazy na jednotlivé řádky a nezahrnují HTML těl v seznamu.
- Testy používají falešné SMTP/IMAP/AI; žádný test neposílá skutečný email.
  Doručení v běžných klientech lze následně ručně ověřit kontrolovanou zprávou.

Po implementaci doplnit business testy do uvedených sad a samostatné testy
RichText/nastavení. Lokální testy standardně nespouštět a nečekat na CI;
výsledky CI ověří zadavatel. Spustit formatter připnutým toolchainem podle AGENTS.md
a existující build assetů. Implementační PR obsahuje automatické regresní testy;
lokálně se podle AGENTS.md nespouštěly.

## Nasazení a rizika

Implementace bude vyžadovat aditivní databázovou migraci a nové asset závislosti;
nevyžaduje novou službu, SMTP účet ani env proměnné. Migraci nasadit před novým
kódem. Zachovat limity, UUID a dosavadní zámky/idempotenci; stará data ani doklady
neměnit. Prázdné nastavení umožní první spuštění bez ručního zásahu.

Při případném návratu ke starší aplikaci textové odvozeniny zachovají čitelnost,
ale starý kód nesmí upravovat nové HTML koncepty: mohl by oddělit text od HTML.
Proto před návratem uzavřít editory a poštu ponechat do opravy jen ke čtení,
nebo připravit výslovný převod dotčených konceptů do prostého textu. Datové
sloupce při návratu neodstraňovat; neměnné MIME ve frontě zůstává použitelné.

## Dokumentace knihoven ověřená pro plán

Přes Context7 byly ověřeny tyto podklady; konkrétní API při implementaci znovu
porovnat s připnutými verzemi závislostí:

- [Tiptap: výstup HTML](https://tiptap.dev/docs/guides/output-json-html).
- [Tiptap: setContent](https://tiptap.dev/docs/editor/api/commands/content/set-content):
  serverová náhrada obsahu nesmí vytvářet smyčku update událostí; v3 změnila výchozí
  chování `emitUpdate`. Schéma editoru nenahrazuje serverovou sanitizaci.
- [LiveView: JS interop](https://hexdocs.pm/phoenix_live_view/js-interop.html)
  a [formuláře](https://hexdocs.pm/phoenix_live_view/form-bindings.html):
  hook lifecycle, ignorovaný DOM, události vlastního vstupu a obnova formuláře.

## Průběh a předání dalšímu chatu

- Hotovo: kroky 1–6, aditivní migrace, RichText, společný podpis, Tiptap a jeho
  synchronizace, multipart snapshoty, důvěryhodné HTML historie a obou čteček,
  regresní testy a browser scénář v CI, dokumentace.
- Ověřeno lokálně: formatter, kompilace bez aplikačních varování a build assetů
  na Elixir 1.20.4 / OTP 29.1. Při opravě CI následně prošlo 75 cílených
  Elixir/LiveView testů a celý automatický browser scénář editoru v Chromiu.
  WebKit a zbývající sady ověří zadavatel v GitHub CI.
- Zbývá: zadavatel ověří výsledky GitHub CI včetně WebKitu; po nasazení lze
  ověřit vzhled kontrolovaného emailu v běžných klientech.
- LiveView: znovu ověřena oficiální dokumentace verze 1.2.13 pro ignorovaný DOM,
  hook lifecycle a obnovu formulářů; pojmenované vstupy jsou mimo ignorovaný DOM.
- Knihovny: Tiptap 3.35.1 a HtmlSanitizeEx 1.5.6 (MIT), závislosti uzamčené.
  Oficiální dokumentace HtmlSanitizeEx: https://hexdocs.pm/html_sanitize_ex/;
  vlastní scrubber a parser byly porovnány se zdroji připnuté verze.
- Výkon: seznamy zůstávají metadatové, historie používá původní dotaz, podpis
  se čte jen při vytvoření konceptu, otevření nastavení nebo výslovném použití.
  Ověřené HTML se přenáší stávajícím upsertem importu. Nový N+1 nebyl nalezen.
- Blokuje: nic pro předání implementace do review.
- Nasazení: migrace před aplikací; žádné nové env proměnné. Rollback viz výše.

### Následná oprava CI

Job `145039654631` pro commit `c34edc4` selhal na třech testových voláních
`:mimemail.decode/1` (nepřidaný volitelný `iconv`) a na neexistujícím
`Plug.Test.clear_session/1`. Testy nyní používají explicitní `encoding: :none`
a `Plug.Conn.clear_session/1`; MIME obsah i kontroly UTF-8 zůstávají zachované.

Lokální browser regrese odhalila také zavření dynamického editoru při reconnectu.
Při připojení se proto předává pouze identita otevřeného editoru a scope; server
před běžnou obnovou formuláře vykreslí stejný formulář. UUID, scope a přístup ke
zdroji se znovu ověří. Tělo ani podpis se nepřidávají do URL nebo browser storage.
Regrese pokrývají globální/rezervační scope, oba pohledy pošty a offline úpravy.
Bez nové migrace, závislosti nebo konfigurace.
