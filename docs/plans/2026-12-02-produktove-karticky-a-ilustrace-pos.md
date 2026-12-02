# Produktové kartičky a společné ilustrace v POS

- Stav: implementováno ve větvi feat/product-cards; čeká na CI a provozní pilot
- Vytvořeno: 2026-12-02
- Aktualizováno: 2026-12-02
- Podklady: main `015d021ff9dff55145a3e79bb2cdc179cd2eba07`, původní SVG a rozhodnutí uživatele v plánovacím chatu.
- Související dokumentace: [POS](../features/POS_SYSTEM.md), [administrace](../features/ADMINISTRATION.md).
- Předání: [zadání pro nový chat](2026-12-02-produktove-karticky-zadani-pro-novy-chat.md).
- Plánovací PR #170 dodal plán a předání. Implementace navazuje z main `2d67f66d87fe4f723c40f70c9a1b9488300d91e3`. Stav ověření je uveden v závěru.

## Problém a očekávaný výsledek

Host si vezme produkt ze samoobslužného baru, ale v tabletu jej může zaúčtovat
pod jinou položkou, například nealkoholické pivo jako limonádu. U vybraných
produktů budou kartičky s obrázkem a přesným aktuálním názvem produktu v POS.
Stejná ilustrace se zobrazí na kartičce i při výběru produktu v tabletu.

Správce může pro libovolný produkt vytvořit obrázek a vytisknout kartičku.
Jednou vytvořený obrázek se trvale uloží a používá opakovaně. Běžné otevření POS,
náhled, změna názvu ani opakovaný tisk nesmějí spouštět placené generování.

Produkty jsou dynamický katalog: názvy, členění i nabídka se mohou měnit.
Řešení nesmí obsahovat pevnou sadu typů jako pivo, limonáda nebo sušenka,
přejmenovávat katalog ani odvozovat účetní zařazení z AI obrázku.

## Současný stav a podklady

Původní návrhy jsou v adresáři
[Cenovky samoobslužný bar – SVG](https://drive.google.com/drive/folders/18NkEGWGqZz4FvfL_VWnuUBbGpyXiW2JM).
Bylo nalezeno 10 SVG a ZIP. Zdrojové SVG nealko a točené pivo mají rozměr
100 × 140 mm, krémové pozadí `#F6F1E7`, tmavě zelenou `#26352D`,
doplňkovou `#788178`, linku `#B8B5A9`, značku Jindřichův dům, jednoduchou
kresbu, název, množství, cenu a pokyn „Zapiš jako → …“.
Jsou vizuálním podkladem; jejich staré názvy a ceny nejsou aktuální katalog.

| Oblast | Ověřený stav a místo navázání |
| --- | --- |
| Produkt | `lib/cozy_checkout/catalog/product.ex`: UUID, name, description, active, visible_in_pos, category, unit, default_unit_amounts, soft delete. Obrázek ani jeho popis zde nejsou. |
| Katalog | `lib/cozy_checkout/catalog.ex`: seznamy produktů pro administraci/POS, kategorie a rychlé volby. Kategorie jsou již preloadované. |
| Administrace | `lib/cozy_checkout_web/live/product_live/index.ex` a `form_component.ex`: seznam, filtry a editace produktu. |
| POS | `lib/cozy_checkout_web/live/pos_live/order_management.ex` a `order_management.html.heex`: produkty v kategoriích a rychlých volbách; nyní bez ilustrací, dlouhé názvy se zkracují. |
| Rychlé volby | `lib/cozy_checkout/catalog/pos_product_shortcut.ex`: odkaz na produkt a volitelné unit_amount. Obrázek patří produktu, nikoli každé rychlé volbě. |
| OpenAI | `config/runtime.exs`: OPENAI_API_KEY už používá vytěžování dokladů a cen surovin. `incoming_documents/extractor.ex` a `kitchen_costs/price_extractor.ex` jsou příklady HTTP integrace, ne hotová integrace pro generování obrázků. |
| Pozadí | Oban a Req jsou existující závislosti; workery mají samostatné fronty. |
| PDF | `lib/cozy_checkout/billing/pdf.ex` a `pdf_browser.ex`: ChromicPDF/Chromium. Znovu použít vhodnou infrastrukturu, nevázat kartičky na vystavování účetních dokladů. |
| Binární soubory | `incoming_documents/document.ex` ukládá originál jako binary v PostgreSQL. Pro malý katalog je stejný princip možným výchozím řešením. |
| Oprávnění | POS je veřejný, administrace chráněná PINem. Zápisy, generování, upload a tiskové exporty patří do administrace. |

Zdroje jsou ověřené na uvedeném commitu. Produkční katalog, tiskárna,
přístup konkrétního API klíče k obrazovému modelu a skutečná kvalita generování
nebyly v tomto plánovacím PR ověřovány.

## Rozsah a potvrzená rozhodnutí

| Datum | Rozhodnutí | Zdroj |
| --- | --- | --- |
| 2026-12-02 | Stejný obrázek na kartičce i u produktu v POS. | Výslovná odpověď uživatele. |
| 2026-12-02 | Dynamické produkty; možnost doplnit popis, podle kterého vznikne obrázek. | Výslovná odpověď uživatele. |
| 2026-12-02 | Zachovat krémový/zelený styl a rozměr 100 × 140 mm. | Výslovná odpověď uživatele. |
| 2026-12-02 | Jednoduché ilustrace, jazyk pouze čeština. | Výslovná odpověď uživatele. |
| 2026-12-02 | Opakovaně negenerovat obrázky pro produkty, které je již mají. | Původní zadání uživatele. |
| 2026-12-02 | Nyní uložit plán do PR a připravit předání novému chatu. | Aktuální zadání uživatele. |

První verze zahrnuje popis obrázku, generování na požádání, vlastní upload,
uloženou ilustraci s náhledem pro POS, jednotlivé a hromadné kartičky
PDF/SVG a přehled chybějících obrázků. Cena na kartičce nebude.
Nevzniká automatické generování při založení každého produktu.

AI vytváří pouze ilustraci. Název produktu, značka a instrukce hostům jsou
textové prvky šablony. Nepřidávat QR objednávání, rozpoznávání výrobků,
překlady, novou kategorizaci, přepis skladových jednotek ani změny účtování.
Nové SKU a nové produkty dál vznikají běžnou správou katalogu.

## Navržené řešení

### Administrace a uživatelský postup

Do editace produktu přidat část „Obrázek a kartička“:

- Samostatný nepovinný „Popis pro obrázek“; existující description ponechat
  pro obecný popis produktu. Název je základ promptu, k tomu vlastní upřesnění,
  například „Hnědá pivní láhev bez etikety, vedle malá sklenice“.
- Náhled uložené ilustrace a stav generování; popis nemusí být povinný,
  ale musí pomoci rozlišit podobné produkty bez seznamu napevno.
- „Vygenerovat obrázek“ pro chybějící ilustraci, „Vygenerovat znovu“
  pro vědomou náhradu a „Nahrát vlastní obrázek“.
- „Náhled kartičky“, „Stáhnout PDF“ a „Stáhnout SVG“.
- Změna názvu ani popisu obrázku sama API nevolá. U změněného vstupu ukázat
  nenápadnou informaci a nabídnout ruční obnovení. Změna názvu ihned mění
  text příští kartičky, nezahazuje použitelný obrázek.

V seznamu produktů doplnit výběr více produktů a filtr „Bez obrázku“.
Akce „Vygenerovat chybějící obrázky vybraným produktům“ před zařazením ukáže
počet skutečně chybějících obrázků. Existující ilustrace i již běžící úlohy
přeskočí; hromadná regenerace hotových obrázků není výchozí akce.
Výběr a export musí respektovat stránkování a nesmějí potichu přibrat jiné produkty.

Produkt bez ilustrace dál funguje v POS. Tisk jeho kartičky umožnit s neutrálním
zástupným motivem a jasným upozorněním v administrativním náhledu; tisk nesmí
skrytě objednat generování. Hotový obrázek se po úspěšném uložení automaticky
použije, bez nového povinného schvalovacího procesu.

### Vizuální a obsahový kontrakt

Společný styl promptu: jednoduchá čitelná ilustrace jednoho produktu,
tmavě zelené linky, omezené detaily a dostatek volného místa pro malý náhled.
Jednotné pozadí/sloučení s krémovou kartičkou řešit konzistentně.
Model nemá kreslit název, cenovku, logo ani jiné texty; ty skládá aplikace.
Nevymýšlet značku, obsah alkoholu, obal nebo certifikaci, které nebyly zadány.
Konkrétní motiv vychází z produktu a volného popisu, nikoli z pevné taxonomie.

Kartička má malou značku Jindřichův dům / samoobslužný bar, výraznou ilustraci,
přesný aktuální název a krátký pokyn „V tabletu vyber tuto položku“.
Důraz je na rozpoznání názvu, nikoli na velikost hlavičky.
Použít čitelný font s českou diakritikou a předvídatelné zalamování.
Dlouhý název se nesmí oříznout ani změnit na jiný „hezčí“ název.

Jedna ilustrace patří stabilnímu UUID produktu. Produkt s více porcemi sdílí
obrázek v každé rychlé volbě; POS zachová existující množství a ceny.
Kartička první verze identifikuje produkt. Nevkládat univerzální „1 kus“
k produktům vedeným v ml/L ani z obrázku odvozovat velikost porce.
Případné samostatné kartičky pro každou porci jsou další rozšíření.

### Datový model a trvalé uložení

Aditivní migrací doplnit nullable `products.image_description`.
Doporučený model pro první verzi je samostatná tabulka `product_images`
s jedním aktuálním záznamem na product_id:

- UUID a unikátní product_id, uložené obrazové bytes a malý POS náhled,
  MIME, rozměry, velikost, digest/verze média, zdroj generated/uploaded;
- snapshot názvu a popisu použitých při generování, verze společného stylu,
  model a čas vytvoření; pro upload odpovídající metadata bez fiktivního modelu;
- odkaz/verze aktuálního požadavku pro ochranu před opožděným výsledkem.

Požadavky na generování vést odděleně, například v `product_image_generations`:
product_id, request UUID, snapshot vstupů, stav, pokusy, diagnostika a timestamps.
Jeden aktivní požadavek na produkt zajistit také DB omezením, ne jen UI.
Přesné názvy a rozdělení polí upravit podle aktuálních konvencí aplikace.

Menší optimalizované soubory uložit v PostgreSQL v oddělené tabulce.
Nevkládat binární data do každého běžného dotazu na produkty ani do LiveView assigns.
Tím první verze nepotřebuje novou externí službu a soubory jsou součástí DB záloh.
Před implementací ověřit limity velikosti a dostupnou knihovnu pro kontrolu
a zmenšení obrázků; novou závislost přidat jen pokud chybí vhodná stávající.

Přetrvávat skutečné bytes, nikoli dočasnou URL z OpenAI nebo data v kontejnerovém
/tmp. Nahrání vlastního obrázku i úspěšná regenerace vytvoří novou verzi média.
Původní funkční obrázek zůstane aktivní, dokud není nová verze kompletně uložená.
Mazání produktu zachová soft delete; skrytí/neaktivita nevymaže ilustraci.

### OpenAI, fronta a souběh

Samostatný kontext generování, klient přes Req a Oban worker s malou vlastní
frontou, například souběh 1. Sdílet OPENAI_API_KEY, ale mít oddělenou konfiguraci
obrazového modelu, kvality a limitů. Model pro čtení účtenek nepoužít automaticky.
Konkrétní podporovaný obrazový model a API tvar ověřit v aktuální dokumentaci
při implementaci, nepřebírat staré názvy nebo ceny z paměti.

Základní životní cyklus: chybí → queued → generating → ready / failed /
needs_attention. Při regeneraci je stav požadavku nezávislý na stále aktivní
předchozí ilustraci.

1. V krátké DB transakci ověřit produkt, existující ilustraci a aktivní požadavek;
   uložit snapshot vstupů a Oban job atomicky. Pro missing-only akci znovu
   ověřit nepřítomnost obrázku také při převzetí úlohy.
2. Před externím POST trvale zaznamenat záměr a identitu pokusu.
   Síťové volání provést mimo DB transakci a mimo dlouhý řádkový zámek.
3. Automatické HTTP retry u placeného POST vypnout. Worker může bezpečně
   opakovat kroky před odesláním a prokazatelné odmítnutí podle API kontraktu.
   Timeout, pád po odeslání nebo nepotvrzený výsledek nesmějí spustit
   nový placený POST naslepo; nastavit needs_attention a nabídnout ruční nový pokus.
   Neslibovat exactly-once na straně externího API.
4. Výsledek validovat a uložit s podmínkou aktuálního request UUID/verze vstupů.
   Starý worker nepřepíše novější upload, změněné zadání ani novější generování.
   Při neúspěšné náhradě ponechat původní aktivní obrázek.
5. Obnovu zaseknutých queued/generating stavů řešit podle trvalých záznamů
   a existujících vzorů obnovy běhů; znovuspuštění jobu není povolení k novému POST.

Systémové instrukce oddělit od názvu/popisu produktu; ty jsou vstupní data.
Do AI neposílat ceny, účty hostů ani další nesouvisející data.
Zobrazovat srozumitelné chyby a neserializovat klíče do logů či job arguments.
Kontrola vizuální správnosti proběhne v administrativním náhledu/pilotu;
technická validace obrázku sama nepozná, zda sklenice připomíná správný nápoj.

### POS, oprávnění a výkon

Ilustraci zobrazit u produktů v kategoriích i rychlých volbách.
Zachovat dotykové cíle, rychlost přidání, ceny a volbu množství.
Názvy nekrátit tak, aby zmizelo rozlišení položek; použít rozumné zalamování.
Při chybě načtení obrázku zůstane název a ovládání plně použitelné.

Veřejný endpoint vydává pouze určený aktuální obrázek/náhled viditelného produktu
s odpovídajícími pravidly kategorií. Nepřístupné jsou prompty, chyby běhů,
API metadata a admin exporty. Generování, upload a tisk zachovají PIN ochranu.
Upload první verze omezit na validované PNG/JPEG/WebP se stropem bytes a pixelů;
nepřijímat aktivní SVG/HTML jako uživatelský obrázek.

Riziko N+1: metadata nelze dotazovat pro každý produkt zvlášť. Návrh je
hromadný preload/join metadat do již existujících seznamů, sdílený pro kategorie
a rychlé volby, bez tahání plných binárních dat. U hromadného exportu načíst
vybrané obrázky po omezených dávkách a znovu použít již načtené soubory.
Veřejné obrázky mají verzované URL, cache a ETag; běžné obnovy POS nevolají AI.

AGENTS.md požaduje upozornění na N+1 a souhlas s efektivnějším řešením.
Konkrétní technické provedení hromadného načítání je zde návrhem, nikoli
zaznamenaným výslovným souhlasem uživatele. Při implementaci tuto podmínku
vyřešit podle aktuálního zadání a AGENTS.md; nevyžadovat znovu rozhodnuté
produktové preference.

### Tisk a export

Jedna společná šablona vytváří jednotlivé SVG a tiskové PDF. Obrázek do SVG/PDF
vložit, nespoléhat na dočasné vzdálené URL. Text správně escapovat.
Náhled a stažený výstup používají stejný obsah, rozměry a verzi šablony.

A4 na výšku: 2 × 2 kartičky 100 × 140 mm se vejdou jen s malou rezervou
(10 mm vodorovně, 17 mm svisle celkem). Ořezové značky umístit do této rezervy,
bez spadávky. Ověřit tisknutelné okraje konkrétní tiskárny a fonty.
Pokud tiskárna čtyři kusy nepobere, nabídnout rozložení se dvěma kartičkami
na A4; kartičku potichu nezmenšovat. Tisk v měřítku 100 % / skutečná velikost.

Hromadný export zachová explicitní výběr a po dosažení předem daného limitu
jej rozdělí nebo vysvětlí omezení. Rendering frontovat/omezit tak, aby
hromadný tisk neblokoval PDF účetních dokladů.
Nejdřív ověřit vhodnost společného PdfBrowser a jeho serializace.

Po úspěšném exportu lze zaznamenat otisk name + image version + template version.
Změna pak v administraci nabídne „Změněno od posledního exportu — přetisknout“.
Export není důkaz fyzického tisku. Při souběžné editaci označit export
snapshotem skutečně použitých dat; nová změna nesmí být mylně označena za vytištěnou.

## Postup realizace

- [x] Fetch aktuálního main; porovnat kód s podklady, přečíst AGENTS.md a relevantní testy.
- [x] Ověřit podporované OpenAI Images API, knihovny pro obrázky/PDF a navrhnout přesné limity.
- [x] Vyřešit podmínku AGENTS.md pro navržené hromadné načítání bez N+1.
- [x] Přidat aditivní migrace, image_description, média a běhy s DB ochranou souběhu.
- [x] Implementovat uložené obrázky, vlastní upload, náhledy a veřejné čtení s cache.
- [x] Přidat klienta, Oban frontu, missing-only akce, ochranu nejistých pokusů a starých výsledků.
- [x] Doplnit administraci jednotlivých produktů a hromadné akce s průběhem.
- [x] Přidat společné ilustrace do kategorií i rychlých voleb; zkontrolovat dlouhé názvy.
- [x] Implementovat společnou šablonu 100 × 140 mm, SVG, jednotlivý/hromadný A4 PDF export.
- [x] Doplnit snapshot exportu a informaci o potřebě přetisku.
- [x] Přidat relevantní regresní testy; aktualizovat POS_SYSTEM.md a stav tohoto plánu.
- [x] Provést formatter dle AGENTS.md, otevřít implementační PR a popsat omezení ověření.
- [ ] Pilot na třech různých produktech, tablet a skutečný tisk v měřítku 100 %.

## Ověření a podmínky dokončení

1. Libovolný nový produkt bez pevně známého typu: název + vlastní popis → job →
   uložený obrázek → stejná ilustrace v POS i na kartičce.
2. Opakované otevření/náhled/tisk a změna názvu či popisu bez explicitní regenerace:
   žádné nové volání OpenAI. Uložený soubor funguje i po restartu a bez API připojení.
3. Hromadné missing-only generování přeskočí hotové i běžící produkty.
   Dvojklik a dva souběžné požadavky nevytvoří dvě aktivní generace.
4. Req.Test scénáře: úspěch, odmítnutí, timeout po odeslání, pád workeru,
   neplatné bytes a chyba uložení; nejistý pokus se neodesílá automaticky znovu.
5. Během generování změnit zadání, nahrát vlastní obrázek a skrýt/smazat produkt:
   opožděný výsledek nepřepíše novější stav. Neúspěšná regenerace zachová starý obrázek.
6. Zápisy, generování a export bez PINu neprojdou; veřejné čtení nevydává
   metadata běhů a nedostupná média. Upload kontroluje skutečný formát a limity.
7. POS kategorie i rychlé volby: shodný obrázek, čitelná diakritika a dlouhý název,
   fungující náhrada při chybě obrázku, zachované množství/ceny/ovládání.
8. SVG/PDF: žádná cena, správný aktuální název a vložený obrázek, fyzických
   100 × 140 mm, zalamování, multipage, explicitní výběr a bezpečný text.
   Ověřit měřítko, fonty a dostupnost Chromium.
9. Počet metadata SELECTů při načtení seznamu nesmí růst po jednom s každým
   produktem; test porovná malou a větší sadu. Seznam netahá originální bytes.
10. Přejmenování nebo změna obrázku/šablony po exportu ukáže potřebu přetisku.
    Souběžná změna během exportu zůstane rozpoznaná.
11. Pilot: tři vybrané aktuální produkty odlišného charakteru, mezi nimi
    zaměnitelné nápoje; zkontrolovat srozumitelnost ilustrací, shodu s POS,
    tablet a reálný výtisk. Nezakládat pilotní produkty automaticky v produkci.

Testy klienta používají Req.Test, žádné placené AI požadavky z testů.
Lokální testy se standardně nespouštějí podle AGENTS.md; GitHub CI ověří uživatel.
Plánovací PR ověřuje dokumentaci a odkazy, nikoli implementaci nebo kvalitu obrázků.

## Nasazení a rizika

Implementace přidá aditivní migrace a samostatnou Oban frontu. Návrh konfigurace:
PRODUCT_IMAGES_ENABLED, PRODUCT_IMAGES_OPENAI_MODEL a podle potřeby omezené
nastavení kvality/limitů. Zachovat OPENAI_API_KEY jako serverový secret.
Finální názvy uvést v implementačním PR a návodu, nedomýšlet produkční hodnoty.

Existující produkty začnou bez obrázku; žádný plošný backfill nevolá OpenAI.
Nejdřív ověřit generování na jednom produktu a potom použít výběrovou dávku.
Chyba nebo vypnutí AI ponechá existující média, POS, upload a tisk použitelné.
Při návratu aplikace na starou verzi zastavit nové úlohy a zachovat nová data;
destruktivní down migrace není běžný provozní rollback.

Hlavní rizika: nepřesná ilustrace z obecného popisu, duplicitní zpoplatnění
po nejasném výsledku API, objem DB obrázků, vytížení PDF rendereru a tisknutelné
okraje A4. Ošetření popisují příslušné části výše. Změny se netýkají cenové
logiky, historie nákupů, zásob ani vydaných účetních dokumentů.

## Otevřené otázky

Žádná další otázka k vzhledu, jazyku nebo dynamice produktů nezůstává.
Technická realizace ověří obrazový model, rozměry/kvalitu výstupu, limit bytes
a pixelů, knihovnu pro náhledy a reálné okraje tiskárny.
Požadavek AGENTS.md na souhlas s řešením N+1 je výslovně uveden výše.

## Průběh implementace a zbývající ověření

- Základ: čerstvě stažený `origin/main` `2d67f66d87fe4f723c40f70c9a1b9488300d91e3`,
  včetně sloučeného plánovacího PR #170. Checkout byl čistý. Struktura katalogu,
  POS, PINu, Obanu a PDF odpovídala plánu; nové závislosti nebyly potřeba.
- Souhlas s N+1 řešením: uživatel v implementačním chatu výslovně potvrdil
  „Schvaluji hromadné načítání“. Metadata se preloadují hromadně bez bytes;
  export načítá explicitně vybraná média po dávkách osmi. Test porovnává počet
  SELECTů pro malý a větší katalog i rychlé volby.
- Implementováno: aditivní migrace, samostatný popis, DB média a náhledy,
  verzované URL/ETag, validovaný upload, Images klient, Oban fronta i obnova,
  rezervace placeného pokusu, ochrana souběhu a starých výsledků, administrace,
  chybějící obrázky a hromadné akce, ilustrace v POS, sdílené SVG/A4 PDF,
  snapshot exportu a přetisk. Výběr je omezen na aktuální stránku a 40 položek.
- Limity: vstup 8 MB, 16 megapixelů / 8192 px, jeden snímek PNG/JPEG/WebP;
  optimalizovaný JPEG do 1024 px / 4 MB, náhled do 240 px / 256 kB.
  ImageMagick již byl v Dockeru i CI. PDF má samostatný offline Chromium profil
  a jeden serializovaný session pool; původní billing profil zůstává oddělený.
- Ověření API a knihoven: aktuální Context7 dokumentace Phoenix LiveView,
  Ecto, Req, Oban a [OpenAI Images API](https://developers.openai.com/api/reference/resources/images/methods/generate),
  doplněná zdrojovým kódem nainstalovaného ChromicPDF a Req.
  Původní výchozí model v kódu je `gpt-image-1.5`, JPEG 1024 × 1024, kvalita medium;
  model/kvalita jsou samostatně konfigurovatelné. API klíč ani placené
  generování se automatickými kontrolami neověřovaly.
- Přidány regresní testy domény, souběhu, chyb Req.Test, ukládání, uploadu,
  oprávnění, dlouhých názvů, POS porcí, exportů a skutečného Chromium PDF.
  Lokální testovací sada nebyla spuštěna dle AGENTS.md; CI ověří uživatel.
- Lokální technická kontrola: připnutý Elixir 1.20.4 / Erlang 29.1,
  kompilace s warnings-as-errors, projektový formatter a sestavení JS/CSS přes
  `MIX_ENV=test mix assets.build`. Samostatný ruční
  render pěti syntetických kartiček bez databáze a AI vytvořil A4 PDF
  o dvou stranách s českými fonty a vloženými médii. Kontrola přes pdfinfo,
  pdftotext a náhled rasterizované stránky; nejde o fyzický tisk ani
  vizuální pilot skutečných produktů.
- Produkční nasazení ani skutečné placené generování neproběhlo.
- Zbývá po CI: pilot tří aktuálních produktů (včetně zaměnitelných nápojů),
  ověření klíče/modelu a kvality ilustrací, tablet, tisk 100 % a okraje tiskárny.
  Export není potvrzením fyzického tisku. Podmínka dokončení 11 zůstává otevřená.

### Provozní doplnění 02.12. 2026: obrazový model

Uživatel nahlásil HTTP 400. Stránka konkrétního modelu následně potvrdila,
že `gpt-image-1.5` byl ukončen dne 01.12. 2026, přestože jej obecný API
seznam ještě obsahoval. Po explicitním nastavení
`PRODUCT_IMAGES_OPENAI_MODEL=gpt-image-2.6-sunburst`, restartu aplikace
a spuštění nového generování uživatel potvrdil funkčnost. Původní fallback
v kódu se touto dokumentační úpravou nemění. Postup a zdroje jsou zapsány
v [popisu funkce](../features/POS_SYSTEM.md#model-a-řešení-chyby-http-400).
Toto potvrzení nenahrazuje celý pilot tří produktů, tabletu a fyzického tisku.
