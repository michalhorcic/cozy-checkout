# Menu pobytu přímo ze seznamu rezervací

- Stav: návrh; rozsah vyjasněný s uživatelem, implementace nezahájena
- Vytvořeno a aktualizováno: 2026-12-16
- Podklad: `origin/main` na commitu `ac7f817`
- Současné chování: [Stravování a kuchyň](../features/CATERING.md)

## Cíl a potvrzený rozsah

Ze seznamu rezervací otevřít jídelníček skupiny, vyměnit několik receptů nebo
vytvořit vlastní rozpis. Bez zakládání další standardní varianty menu, zadávání
počtu dnů a opakovaného vyplňování stravování.

Uživatel potvrdil:

- Jedna rezervace má jedno menu pro celou skupinu, bez rozdělování porcí podle diet.
- Rozpis vychází z termínu, penze a prvního/posledního jídla v rezervaci.
- Úpravy se musí projevit v rezervaci i ve výstupech pro kuchyni.
- Silvestr znamená více chodů v jedné večeři, nikoli další samostatný čas podání.
- „Bez rajčat“ stačí řešit výběrem jiného existujícího receptu.
- Hromadné načítání stavů menu a receptů je schválené kvůli prevenci N+1 dotazů.
- Ovládání má být stručné, bez vysvětlujících odstavců a povinných poznámek.

Mimo tuto etapu zůstávají místní změny surovin receptury, souběžná dietní menu,
samostatná podání navíc, jiné počty porcí pro jednotlivé chody a ukládání
vlastního menu zpět mezi standardní varianty. Název „vegetariánské“ ani poznámka
automaticky neověřují složení jídla; rozhoduje vybraný recept.

## Ověřený současný stav

- `BookingLive.Index.catering_cells/1` nabízí vhodné standardní varianty přímo
  v seznamu. Odkaz na menu se objeví až po přiřazení. Vlastní tvorba chybí.
- `booking_menu_summaries/1` už načítá menu seznamu hromadně.
- `BookingLive.Menu` má před uloženým jídelníčkem velký formulář pro přiřazení
  varianty. Jednotlivé podání lze upravit ve sdíleném `MenuEditorComponent`.
- `BookingMenu` a jeho položky už patří rezervaci. Přiřazení kopíruje vazby
  na recepty; pozdější změna standardní varianty tuto sestavu nepřepíše.
- `BookingMenu` vyžaduje `menu_variant_id`, `variant_name` a `source_revision`
  v changesetu i v databázi. To brání založení jídelníčku bez standardní varianty.
- `BookingMenuItem` má hlavní recept, seřazené další recepty a příznak ruční
  úpravy. Více chodů ve večeři už pokryje existující vazba `BookingSupplement`.
- `SlotSchedule` generuje snídani/oběd/večeři podle dnů a hranic pobytu;
  `PortionCounts` počítá porce nezávisle na sestavě receptů.
- Změna termínu či stravování označí menu jako neaktuální. Dnešní náprava
  vyžaduje znovu použít vhodnou variantu, což vlastnímu menu nevyhovuje.
- Nákup a spotřeba už počítají všechny připojené recepty. Nákup hlásí chybějící
  hlavní recept a umí částečný výsledek. Plánovač a tisk čtou menu skupin.
- Receptury jsou sdílené a živé. Jejich úprava platí i v minulých menu;
  tento návrh zavádí samostatnou sestavu pobytu, nikoli kopie receptur.

Podklady: `lib/cozy_checkout_web/live/booking_live/{index.ex,menu.ex,menu.html.heex}`,
`lib/cozy_checkout/meals/{menu_planning.ex,menu_recipes.ex,slot_schedule.ex}`,
`lib/cozy_checkout_web/live/meal_planner_live/menu_editor_component.*`,
`lib/cozy_checkout/{recipes/consumption.ex,kitchen/shopping_list.ex,cooking.ex}`
a migrace `20261021190000_create_stay_menu_variants.exs`.

## Uživatelský postup

### V seznamu rezervací

Ve sloupci Menu bude pro stravovaný pobyt vždy dostupné **Vytvořit menu** nebo
název přiřazeného menu s akcí **Upravit menu**. Obojí otevře stejnou stránku
`/admin/bookings/:booking_id/menu`. Návrat zachová hledání, filtry a stránkování.
Rychlý výběr vhodné standardní varianty lze zachovat pro dosud nepřiřazené menu.
U existujícího menu vede změna základu přes náhled na stránce menu.

Zdroj se zobrazí jako název varianty nebo **Vlastní menu**. Vedle něj nejvýše
jeden aktuální stav: **Upravené**, **Chybí N jídel** nebo **Zkontrolovat rozpis**.
Neaktuálnost má přednost, pak neúplnost, nakonec ruční úpravy.
Nejde o několik souběžných štítků a vysvětlujících vět.

### Bez přiřazeného menu

Dvě možnosti: **Použít menu** (výběr odpovídající standardní varianty) a
**Vytvořit vlastní**. Není nutné předem pojmenovat vlastní menu.

Vlastní tvorba otevře rovnou rozpis podle rezervace. Dny budou mít skutečná
data. Například 2 noci s plnou penzí od páteční večeře do nedělní snídaně
vytvoří 5 podání. Penze, první a poslední jídlo se zde znovu nezadávají.
Nové snídaně převezmou existující výchozí Snídaňový bufet, pokud je dostupný.
Snídaně zůstanou standardně sbalené; jejich chybějící recept bude viditelný ve stavu menu.
Bez výchozího bufetu se neúplnost nesmí skrýt ani nahradit textem.

Rozpis lze připravovat i před zadáním počtů osob, stejně jako u dnešního
přiřazení varianty. Neznámé počty se ukážou jako nevyplněné, nikoli jako nula;
výstupy nesmějí předstírat známé porce. Chybějící termín nebo hranice stravování
nabídnou jedinou akci **Doplnit stravování**. Bez stravy se menu neplánuje.

### S přiřazeným menu

Hlavním obsahem stránky je rozpis po dnech, nikoli formulář pro přiřazení varianty.
Stručná hlavička ukáže skupinu, termín, počet nocí, penzi a porce.
Každé podání obsahuje vybrané recepty a ikonové akce s přístupnými popisky.
Výměna receptu využije současnou vyhledávací knihovnu, další recept přidá
**Přidat chod**. Chody lze odebrat a seřadit.

Například silvestrovská večeře může obsahovat hlavní recept, polévku, dezert
a raut. Interně zůstane jeden hlavní recept a seřazené doplňkové recepty;
nevzniká nový typ jídla ani nový model chodů. Každý recept se počítá pro celou
skupinu. Počet strávníků ani počet podání se přidáním chodu nezvyšuje.

Změny se připravují v jednom editoru celého pobytu a potvrdí akcí **Uložit**.
**Zrušit** zahodí rozepsané změny; odchod s neuloženými změnami využije současnou
ochranu editoru. Poznámka zůstane volitelná a sbalená za ikonou.
Žádné povinné pojmenovávání změn, důvod úpravy ani doprovodné poučky.

**Použít jiné menu** bude vedlejší akce. Zachová dnešní náhled, kontrolu souběhu
a ochranu ručních úprav; jejich přepsání vyžaduje výslovný výběr.
Změna menu nikdy automaticky nevytvoří standardní variantu ani neupraví recepturu.

### Když se změní pobyt

Po změně počtů osob se porce ihned přepočtou a sestava receptů zůstane.
Po změně termínu, penze nebo hranic podání nabídne vlastní i převzaté menu
akci **Upravit rozpis** bez nutnosti vybrat standardní variantu.

Náhled navrhne zachování jídel podle relativního dne pobytu a typu podání.
Při posunu stejného pobytu tím přesune celou sestavu i ruční úpravy na nová data.
Přidaná podání budou prázdná, snídaně s výchozím bufetem. Vypadávající vyplněná
podání se ukážou k potvrzení; nikdy se nesmažou tiše. Náhled ukáže původní
i nová data. Po potvrzení se uloží nový podpis rezervace. Do té doby zůstane
menu neaktuální a kuchyně nebude používat nesprávná data.

## Technický návrh

### Data a kontexty

1. Migrací umožnit `NULL` v `booking_menus.menu_variant_id`, `variant_name`
   a `source_revision`; zdrojové údaje ponechat buď kompletní, nebo všechny
   prázdné, ideálně s databázovým CHECK. Původní záznamy se nemění.
   `booking_signature`, UUID a unikátní menu na rezervaci zůstávají povinné.
2. Přidat `lock_version` menu s výchozí hodnotou pro stávající řádky.
   Všechny zápisové cesty včetně starší editace jednotlivého podání, povolení
   přepsání a použití varianty musí sdílet zamykání a změnu verze.
3. V `MenuPlanning` doplnit sestavení vlastního rozpisu a náhled/uložení jeho
   aktualizace. Využít `SlotSchedule`, žádný pomocný záznam v `menu_variants`.
   Vlastní rozpis vzniká nejprve jako návrh; otevření stránky nic neukládá.
4. V `MenuRecipes` doplnit atomické uložení celého menu pobytu. Server odvodí
   povolené souřadnice z rezervace a ověří vlastnictví všech položek, jedinečnost
   receptů v podání, archivované recepty a verzi načtených podkladů.
   Zachovat ID nezměněných podání a kontrolu původních textových položek.
5. Zámek rezervace, kontrola podpisu a revize menu zabrání uložení zastaralého
   formuláře i souběžnému založení dvou menu. Porce se nikdy nepřebírají jako
   důvěryhodná hodnota z klienta. Při souběhu se nic částečně neuloží.
6. Rozpracované menu lze uložit. Stav úplnosti se odvodí z rozpisu a vazeb,
   neukládá se další nezávislý stav. Ručně změněná podání zůstávají chráněná
   při použití varianty; prázdné vygenerované podání samo o sobě ruční úprava není.
7. Pro seznam vracet zdroj, neaktuálnost, ruční úpravy a počet nedoplněných
   podání hromadně. Žádné volání `get_booking_menu/1` v cyklu rezervací.
   Editor načte vybrané recepty společně a zachová stránkované hledání knihovny.

### Rozhraní a kuchyň

- Rozšířit sdílený `MenuEditorComponent` o režim celého menu pobytu. Sdílet
  výběr receptů, pořadí chodů, skrytí snídaní a vrácení neuložených změn.
  Termín a stravování jsou v tomto režimu odvozené z rezervace.
- Zachovat stávající odkazy na úpravu konkrétního podání; nasměrovat je na
  stejné rozhraní se zaměřením daného řádku, nebudovat druhý editor.
- Ošetřit chybějící zdroj varianty ve všech názvech, výběrech, plánovači,
  tisku a nákupu. Ověřit všechny čtenáře zdrojových polí před povolením NULL.
- Platné vyplněné části rozpracovaného menu se mohou promítnout do kuchyně
  a částečného nákupu. Chybějící jídla musejí zůstat viditelná jako chybějící
  pokrytí, nikoli jako kompletní přiřazené menu. Sjednotit odvození pokrytí
  seznamu, plánovače a tisku s existujícími kontrolami nákupu.
- Čerstvě načtený nákup a kalkulace používají novou sestavu. Uložený nákupní
  checklist se obnoví současným přepočtem; uložené výstupy se tiše nepřepisují.
  Zahájené vaření zachová svůj snapshot, nově zahájené převezme aktuální menu.
- Všechny akce zůstanou za současným admin PINem. Nevzniká nová konfigurace,
  finanční výpočet ani změna vystavených dokladů. Selektory nad 30 možností
  budou vyhledávatelné pomocí existující sdílené komponenty.

## Pořadí implementace a ověření

1. **Vlastní menu v kontextech.** Migrace, sestavení rozpisu, společná verze,
   atomické uložení a stav úplnosti. Testy: 2 noci/5 podání, polopenze,
   jednodenní pobyt, neznámé počty, neúplné menu, izolace rezervací a souběh.
2. **Editor a seznam rezervací.** Přímý vstup, nový i existující rozpis,
   výměna receptu a více chodů, uložení/zrušení, návrat do filtrů. LiveView
   testy také ověří, že samotné otevření nic nevytváří a standardní menu se nemění.
3. **Změna termínu a stravování.** Náhled úpravy rozpisu, přesun podle dnů,
   potvrzení odebraných podání, zachování ručních úprav a kontrola nového podpisu.
4. **Kuchyň a regrese.** Plánovač, tisk, nákup, spotřeba a kalkulace s vlastním
   zdrojem, částečným menu a více chody. Zachovat ochranu ručních úprav při
   opětovném použití varianty a chování již zahájeného vaření.
5. **Dokumentace a předání.** Aktualizovat `docs/features/CATERING.md`,
   formátovat připnutým toolchainem, dodat PR s ověřením a limity.

Rozšířit zejména `test/cozy_checkout/meals/{booking_menus_test.exs,menu_recipes_test.exs}`,
`test/cozy_checkout_web/{booking_catering_index_live_test.exs,booking_menu_live_test.exs}`,
`test/cozy_checkout/kitchen/shopping_list_test.exs` a testy spotřeby/kalkulací.
Kontrola počtu SQL dotazů má ověřit, že přidání rezervací nebo chodů nezavádí
samostatný čtecí dotaz pro každý řádek.

Přijímací scénáře:

- Z víkendového menu se vymění recept s rajčaty. Jiná rezervace i standardní
  varianta zůstanou stejné; nákup použije suroviny náhradního receptu.
- Silvestrovská večeře má několik chodů. Všechny jsou v tisku i spotřebě,
  ale 15 hostů stále znamená 15 večeří, nikoli 60.
- Vlastní vegetariánské menu vznikne podle pobytu a neobjeví se mezi variantami.
- Prodloužení či posun pobytu zachová zvolená jídla v potvrzeném novém rozpisu.
- Rozpracované menu není označené za kompletní a souběžná změna pobytu se nepřepíše.
- Mobilní ovládání umožní výběr, výměnu, přidání chodu a uložení bez přetahování.

## Nasazení, rizika a předání

Migrace je aditivní vůči existujícím datům; stará menu zůstanou přiřazená.
Po vzniku vlastních menu není bezpečný prostý návrat ke starému kódu ani obnovení
NOT NULL bez vyřešení těchto záznamů. Návrat musí zachovat jejich obsah.
Největší rizika jsou nezachycený čtenář povinného zdroje, souběžné editory
a skryté chybějící podání; pokrývají je výše uvedené integrační scénáře.

- Hotovo: průzkum aktuálního mainu, vyjasnění rozsahu a tento plán.
- Otevřené obchodní otázky: žádné pro popsanou první etapu.
- Zbývá: implementace všech kroků a provozní ověření.
- Nejbližší krok: po pokynu k implementaci začít daty a kontexty z bodu 1.
- V tomto úkolu se mění pouze dokumentace. Lokální testy se nespouštějí;
  při implementaci se dle AGENTS.md standardně ponechají na GitHub CI,
  jehož výsledky ověří uživatel.
