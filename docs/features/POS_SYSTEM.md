# Samoobslužný bar (POS)

POS je veřejné rozhraní na `/` a `/pos`. Administrace na `/admin` vyžaduje
[PIN](ADMINISTRATION.md#admin-pin). Rozhraní POS je přizpůsobené dotykovému ovládání.

## Běžný postup

1. Vyberte otevřený účet nebo tlačítkem **Nový účet** založte pojmenovaný účet.
2. Seznam zahrnuje otevřené i částečně zaplacené účty, včetně starších účtů
   navázaných na pobyt. Rezervace se nenabízejí a nové účty se na ně nevážou.
3. V účtu `/pos/orders/:id` vybírejte produkty podle kategorií nebo oblíbenosti.
   U produktů s jednotkou vyberte přednastavené nebo vlastní množství.
4. Zkontrolujte položky a celkovou částku. Opakované položky se
   [vizuálně seskupují](VISUAL_GROUPING.md); jednotlivé záznamy lze rozbalit a odebrat.
5. [Platbu](PAYMENT_FUNCTIONALITY.md) nebo rozdělení účtu otevře obsluha po zadání PINu.
   Účtenka je dostupná na `/pos/orders/:id/receipt`.

[Rozlišení standardních a servisních účtů](SERVICE_ORDERS.md) slouží mimo jiné
pro vlastní spotřebu. Hostům zůstává výběr produktů a účtů veřejně dostupný.

## Značky účtů

Každý účet má vlastní chalupářské razítko: lišku, šišku, petrolejku, hříbek,
smrk, klíč, měsíc nad kopcem nebo hrnek. Nový účet dostane předvybranou nejméně
používanou značku mezi otevřenými účty (včetně servisních). Při založení v POS
nebo ve správě ji lze změnit klepnutím; výběr není další povinný krok.
Po vyčerpání osmi motivů se značky mohou opakovat, proto zůstává hlavní název účtu.
Značky nejsou jedinečný identifikátor a souběžné založení může použít stejný motiv.

U nových účtů se značka ukládá do `orders.account_stamp` a při přejmenování
zůstává stejná. Starší účty bez uložené značky používají stálý výběr podle ID.
Razítko se zobrazuje v seznamu i detailu účtu v POS a v detailu ve správě.
Motivy jsou vlastní SVG v `priv/static/images/account-stamps/`, doplněné textovými
popisy pro čtečky; rozlišení nezávisí jen na barvě.

## Pohár štědré ruky

Nad účty je pódium a rozbalovací žebříček. Účty si zachovávají původní pořadí;
jejich karty dostávají zlatý, stříbrný či bronzový odznak, další „Barového parťáka“.
Shodná útrata sdílí pořadí a medaili (například 1., 1., 3.). Nulová útrata nesoutěží.

U účtů propojených s hostem a aktuálním aktivním pobytem se sčítají jeho účty
za tento pobyt, včetně zaplacených. Samostatný účet je jeden soutěžící do uzavření;
jeho počet osob aplikace neeviduje. Útrata vychází z částky po slevách bez spropitného.
Servisní, stornované a smazané účty se nepočítají. Žebříček se v režimu obsluhy
nezobrazuje. Data se načítají při otevření přehledu nebo přepnutí režimu jedním
dotazem s vazbami na pobyt a hosta, bez dotazu pro každého soutěžícího.

## Ceny a data

Položky používají aktivní ceník. Při přidání se ukládá cena a DPH; pozdější změna
katalogu nepřepočítává starý nákup. Součty, slevy a spropitné používají `Decimal`.
Také ve správě se nový účet zakládá pod vlastním názvem, bez výběru rezervace.
Historické vazby účtů zůstávají zachované.
Barové účty jsou oddělené od [fakturace ubytování](BILLING.md).

## Implementace

- `lib/cozy_checkout/sales.ex`: seznam otevřených účtů, tvorba účtů a položek, platby.
- `lib/cozy_checkout_web/live/pos_live/`: výběr účtu a správa objednávky.
- `lib/cozy_checkout_web/live/order_item_grouper.ex`: seskupení pro zobrazení.
- `assets/js/app.js`: importy JavaScriptu a POS hooky včetně dotykového ovládání.
- `lib/cozy_checkout_web/router.ex`: veřejné POS a chráněné administrativní cesty.

Cesty ke zdrojům v dokumentaci jsou relativní ke kořeni repozitáře.

## Ověření

[Finanční sada](../development/FINANCIAL_TESTS.md) pokrývá ceny a platby.
Při ruční kontrole ověřte výběr účtu i založení nového účtu, přidání různých množství,
seskupení a odebrání položek, rozdělení platby, QR náhled a účtenku.
Dotyková gesta je potřeba ověřit na dotykovém zařízení.

## Produktové ilustrace a kartičky

V administraci produktů otevřete **Obrázek a kartička**. Produkt má samostatný
nepovinný **Popis pro obrázek**; obecný popis produktu zůstává beze změny.
Nejprve uložte název a popis, potom spusťte generování nebo nahrajte vlastní
PNG/JPEG/WebP. Upload ověřuje skutečný raster: nejvýše 8 MB, 16 megapixelů,
8192 px na stranu a jeden snímek. ImageMagick vytvoří JPEG do 1024 × 1024 px
(max. 4 MB) a POS náhled do 240 × 240 px (max. 256 kB), odstraní metadata
a průhlednost sloučí s krémovým pozadím. SVG/HTML a animace se nenahrávají.
ImageMagick je již součástí produkčního Docker image i CI.

Jedna uložená ilustrace patří UUID produktu a používá se v kategoriích,
rychlých volbách všech porcí i na kartičce. Média jsou trvale v PostgreSQL
v oddělené tabulce `product_images`, tedy i v databázových zálohách. Běžné
seznamy načítají metadata hromadně bez bytes. Veřejná verzovaná URL ověřuje
viditelnost produktu i kategorie při každém požadavku, podporuje ETag a
revalidaci. Nedostupný obrázek v POS nahradí neutrální motiv; název a ovládání
zůstanou použitelné. Skrytí a soft delete obrázek nemažou.

### Volitelné AI generování

- `PRODUCT_IMAGES_ENABLED=true` zapne generování; výchozí je `false`.
- `OPENAI_API_KEY` zůstává serverovým tajemstvím sdíleným s ostatními integracemi.
- `PRODUCT_IMAGES_OPENAI_MODEL` je samostatný obrazový model. Nastavte jej
  výslovně na `gpt-image-2.6-sunburst` (funkčnost potvrdil uživatel
  dne 02.12. 2026). Nespoléhejte na původní výchozí `gpt-image-1.5`.
- `PRODUCT_IMAGES_OPENAI_QUALITY` má výchozí `medium`; používejte kvalitu
  podporovanou zvoleným modelem.

#### Model a řešení chyby HTTP 400

Model `gpt-image-1.5` existoval, ale OpenAI jej spolu se snapshotem
`gpt-image-1.5-2025-12-16` ukončilo dne **01.12. 2026**. Původní kód jej
stále používá jako výchozí hodnotu, proto je potřeba explicitní konfigurace:

```env
PRODUCT_IMAGES_OPENAI_MODEL=gpt-image-2.6-sunburst
```

Po změně proměnné restartujte aplikaci a tlačítkem spusťte **nové generování**.
Již zařazené požadavky mají model uložený ve snapshotu; změna prostředí je
nepřepíše. Uživatel po této změně potvrdil úspěšné generování. Samotné HTTP 400
neprokazuje chybný API klíč; může znamenat odmítnutý model nebo parametr.
Současná aplikace nezobrazuje tělo chyby OpenAI, takže jiné příčiny nelze
rozlišit pouze podle statusu.

Při příští změně modelu ověřte jeho dostupnost přímo na stránce konkrétního
modelu a v přehledu ukončení podpory; obecný API seznam může obsahovat
historické identifikátory. Zdroje:
[ukončený GPT Image 1.5](https://developers.openai.com/api/docs/models/gpt-image-1.5),
[GPT-Image-2.6 Sunburst](https://developers.openai.com/api/docs/models/gpt-image-2.6-sunburst),
[ukončení podpory modelů](https://developers.openai.com/api/docs/deprecations).

Klient používá Images API `POST /v1/images/generations`, jeden JPEG 1024 × 1024,
bez automatických HTTP retry nebo přesměrování. Oban fronta `product_images`
má souběh 1 na instanci; DB omezení chrání jeden aktivní požadavek na produkt
i mezi instancemi. Požadavek a job se zapisují atomicky. Trvalá rezervace
s UUID pokusu předchází síťovému volání mimo transakci. Timeout, nejasný
HTTP výsledek, neplatná odpověď, chyba uložení či přerušený rezervovaný běh
vyžadují ruční kontrolu (`needs_attention`), nikoli automatický nový POST.
Periodická obnova po 10 minutách rozliší bezpečně opakovatelnou frontu od
nejistého odeslání. Ruční opakování může znamenat další poplatek; aplikace
neslibuje exactly-once na straně OpenAI. API chyby se ukládají jen jako
stručná zpráva bez klíče a těla odpovědi.

Obrázek se generuje pouze explicitní akcí. Otevření POS, náhled, změna
názvu/popisu ani opakovaný export API nevolají. Změněné zadání ukáže upozornění
a zneplatní starý běh, ale ponechá použitelný obrázek. Upload a úspěšná
regenerace uloží novou verzi; neúspěšná náhrada ponechá předchozí.
Vypnutí AI ponechá upload, uložená média, POS i tisk funkční.

V seznamu je filtr **Bez obrázku**, výběr nejvýše 40 produktů a hromadné
missing-only generování s potvrzením skutečného počtu chybějících obrázků.
Hotové a právě běžící produkty přeskočí. Výběr platí pouze pro zobrazenou
stránku; stránkování či změna filtrů jej vymažou. Stav úloh se průběžně obnovuje.

### Tisk

Jedna společná samostatná SVG šablona obsahuje vložený obrázek a fonty
s českou diakritikou. Kartička má **100 × 140 mm**, krémový/zelený styl,
přesný aktuální název a pokyn „V tabletu vyber tuto položku“; nemá cenu ani
vymyšlenou jednotku porce. Dlouhé názvy se zalamují, extrémně dlouhé se zmenší,
žádné znaky se nezahodí. Bez obrázku používá kartička neutrální zástupný motiv,
na který administrativní náhled upozorní.

Správce může stáhnout jednotlivé SVG nebo A4 PDF, případně PDF výslovně
vybraných produktů (nejvýše 40). Obrázky se načítají po dávkách osmi a použije
se snapshot názvu i aktuální verze média z téhož dotazu. A4 na výšku nabízí
čtyři kartičky (2 × 2, boční okraj 5 mm) nebo dvě kartičky pod sebou
(boční okraj 55 mm); horní/dolní okraj je přibližně 8,5 mm. Ořezové značky
jsou mimo kartičky. Kartičky se nikdy automaticky nezmenšují. Tiskněte
**100 % / skutečná velikost** a ověřte tisknutelné okraje konkrétní tiskárny.

PDF používá samostatný lazy Chromium profil a serializovaný renderer,
oddělený od PDF účetních dokladů. Nepotřebuje síť; skripty v dokumentu jsou
vypnuté. Chybějící Chromium nebo překročený limit vrátí srozumitelnou chybu.
Po úspěšném SVG/PDF exportu se uloží otisk skutečně použitých dat. Přejmenování,
nový obrázek nebo změna šablony pak zobrazí **Změněno od posledního exportu —
přetisknout**. Export nepotvrzuje fyzický tisk a náhled otisk nemění.

Migrace `20261202120000_create_product_images` je aditivní; původní produkty
začínají bez obrázků. Neprobíhá placený backfill. Při návratu ke staré verzi
zastavte nové úlohy a zachovejte tabulky; destruktivní down migrace není
provozní rollback. Před nasazením ověřte zálohy, poté proveďte pilot na třech
aktuálních produktech, tablet a skutečný výtisk. Nevytvářejte kvůli pilotu
produkty automaticky v produkci.
