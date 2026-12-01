# Kategorie surovin

Kategorie jsou samostatný číselník `kitchen_ingredient_categories`, oddělený od kategorií POS produktů. Každá surovina odkazuje povinným UUID `category_id` na jednu kategorii. Název se čte z asociace `ingredient.category.name`.

## Použití

- **Suroviny → Kategorie surovin**: založení, přejmenování, archivace a obnovení. Počty zahrnují aktivní i archivované suroviny.
- Akce **Suroviny** u kategorie otevře všechny její suroviny, včetně archivovaných. V úpravě suroviny lze kategorii jednotlivě změnit. Filtr zůstane zachovaný po uložení.
- Kategorii lze archivovat až po přeřazení všech surovin. Archivované názvy zůstávají rezervované; místo opětovného založení se kategorie obnoví.
- V katalogu, editoru receptu i při kontrole účtenky se vybírá existující kategorie přes sdílený vyhledávací prvek. Volné zadání názvu nic automaticky nezakládá. Akce **Přidat kategorii** ji explicitně vytvoří a vybere bez ztráty rozepsané suroviny/receptu/účtenky.
- Správa je dostupná pouze v existující administrátorské PIN relaci. Kategorie se automaticky neslučují.

## Migrace a ochrana duplicit

Migrace `20261201120000_create_ingredient_categories` vytvoří jednu kategorii pro každý přesný původní text, včetně hodnot používaných pouze archivovanými surovinami. Názvy se při migraci neupravují a nepoužívá se žádné mapování překryvů. Přiřazení se doplní hromadně pro každou kategorii a poté se zapne `NOT NULL` a cizí klíč s omezením mazání. Suroviny, jejich UUID, receptové vazby, množství a ceny zůstanou zachované.

Původní sloupec se ponechá jako nepovinný `legacy_category` pro kontrolu migrace. Aplikace jej nečte ani neaktualizuje. Jeho odstranění patří do pozdější úklidové migrace. Zpětná migrace obnoví text podle aktuálního číselníku, tedy i pro nově založené či přeřazené suroviny.

Nové názvy a přejmenování kontroluje databázový trigger podle malých písmen, rozložené diakritiky a sjednocených mezer. Platí i pro přímé SQL zápisy a archivované kategorie. Kontroly stejného normalizovaného názvu se serializují transakčním advisory lockem. Přesné názvy navíc chrání unikátní index. Index normalizovaného klíče je záměrně neunikátní: umožňuje zachovat i případné již existující rozdílné zápisy stejného názvu bez slučování. Trigger se instaluje až po migraci původních hodnot; při nezměněném názvu dovoluje další úpravy těchto původních záznamů.

Zápisy surovin ověřují aktivní kategorii pod sdíleným zámkem. Archivace získává výhradní zámek kategorie před kontrolou jejího použití. Přejmenování a archivace chrání také `lock_version` před přepsáním souběžných změn.

Čtení seznamů a receptových dávek používá `Recipes.ingredient_query/0` s JOINem kategorie. Počet dotazů nezávisí na počtu surovin ani kategorií. Správa načítá počty jedním agregovaným dotazem.

## Ověření

Regrese pokrývají přesná migrovaná přiřazení, databázovou ochranu duplicit, zachování překrývajících se názvů, přejmenování, ruční přeřazení archivovaných surovin, rezervaci archivovaných názvů, souběžné verze, počet dotazů a formuláře včetně vyhledávání a vloženého založení kategorie. Běh testů zajišťuje GitHub CI.
