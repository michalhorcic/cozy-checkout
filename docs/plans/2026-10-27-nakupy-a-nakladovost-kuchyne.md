# Nákupy surovin a nákladovost kuchyně

- Stav k 3. 11. 2026: **implementováno v `main`** od
  [PR #55](https://github.com/michalhorcic/cozy-checkout/pull/55); import,
  administrace, ceny a reporty. Provozní ověření skutečných účtenek a menu
  zůstává samostatné; tato kontrola dokumentace neověřovala výsledky CI.
- Vytvořeno: 2026-10-27
- Aktualizováno: 2026-11-03
- Podklad: plán a rozhodnutí potvrzená uživatelem v chatu.
- Související dokumentace: [Stravování, receptury a nákup](../features/CATERING.md).

Následující plán a záznamy zachovávají historii realizace. Tehdejší pokyny
ponechat změny ve větvi a neslučovat PR již nepopisují aktuální stav.

Od 30. 11. 2026 nový příjem cen nahrazuje [samostatný upload PDF/fotek a výběr cen](2026-11-30-ai-ceny-surovin-z-nakupu.md).
Původní JSON postup níže zachovává historii; aktuální obsluha je v návodu ke stravování.

## Cíl a rozsah

Vytvořit samostatný modul **Nákupy a náklady kuchyně**, který eviduje položkové
nákupy, historii cen a nákladovost receptů a menu rezervací. Napojí se na
existující suroviny, receptury a stravování; nebude vytvářet druhý katalog surovin.

Fotky účtenek zůstanou v ChatGPT. Cozy přijme JSON s přečtenými položkami
a navrženým přiřazením. První verze nepotřebuje OpenAI API ani změnu integrace
ABRA. Souhrnné faktury v ABRA zůstávají samostatnou účetní evidencí.

Výsledky budou označené jako **kalkulované náklady na suroviny**. Nezahrnují
skladové zásoby, skutečný výdej, odpad, práci ani energie.

## Současný stav a napojení

Při plánování byly ověřeny existující kontexty a schémata:

- `Recipes` a `kitchen_ingredients`: stabilní UUID surovin, názvy, archivace
  a základní jednotky kg/l/ks. `Recipes.to_base/3` podporuje převody g → kg
  a ml → l. Katalog se nebude duplikovat ani automaticky měnit importem.
- `Recipe`, `RecipeLine` a `Recipes.Consumption`: receptura má výtěžnost
  `base_servings`; řádky odkazují na suroviny. Výpočet spotřeby už podporuje
  dospělé, děti, dětské koeficienty a doplňky receptů.
- `Meals.MenuPlanning`, `Meals.PortionCounts` a `Kitchen.ShoppingList`:
  přiřazená menu rezervací, konkrétní data jídel, příjezdové a odjezdové porce,
  kontrola neaktuálního menu a neúplných podkladů.
- Menu rezervací odkazují na aktuální receptury. Historickou podobu receptury
  nelze zpětně odvodit; uložený nákladový report proto uchová vlastní snapshot.
- Administrace používá stávající PIN; samostatná účtová autentizace se nepřidává.

## Import a propojení se surovinami

### Předávání podkladů přes ChatGPT

- Cozy nabídne export katalogu do JSONu: stabilní ID surovin, názvy, základní
  jednotky, stav archivace a již potvrzená přiřazení nákupních názvů.
- Uživatel předá export spolu s fotkami účtenky do ChatGPT.
- Součástí modulu bude verzované JSON schéma, vzorový soubor a instrukce pro
  čtení dokladů. ChatGPT vrátí návrh importu; nejasné údaje ponechá prázdné
  a popíše je v upozornění.
- Import nebude obsahovat obrázky ani odkazy, které by Cozy automaticky stahovalo.

Příklad jednoho řádku návrhu; zástupné ID musí při skutečném importu pocházet
z exportu katalogu:

```json
{
  "schema_version": 1,
  "import_id": "550e8400-e29b-41d4-a716-446655440000",
  "receipt": {
    "merchant": "Obchod",
    "purchased_on": "2026-10-27",
    "document_number": "123456",
    "currency": "CZK",
    "total_paid": "59.80"
  },
  "items": [
    {
      "line_number": 1,
      "source_name": "Rajský protlak značka A 140 g",
      "package_count": "2",
      "package_quantity": "140",
      "package_unit": "g",
      "line_total_after_discount": "59.80",
      "proposed_ingredient_id": "<ID protlaku z katalogu>",
      "proposed_ingredient_name": "Protlak",
      "mapping_reason": "Varianta rajského protlaku",
      "warnings": []
    }
  ]
}
```

Částky a množství budou desetinné řetězce. Schéma rozliší balené a vážené zboží;
rozhodující bude celkové nakoupené množství a konečná cena řádku. Příklad výše
ukazuje balené zboží, nikoli celé budoucí validační schéma.

### Pravidla přiřazování

- Vztah je **více nákupních názvů → jedna existující surovina**. Různé značky
  protlaku se mohou propojit se stejným ID.
- Slovník přiřazení bude součástí nového modulu. Klíčem bude obchod
  a normalizovaný nákupní název; zachová se značka i údaj o balení.
  Žádné automatické slučování podle podobnosti.
- Známé přiřazení se předvyplní. Nové návrhy a konflikty musí uživatel potvrdit;
  nakonec potvrdí celý nákup.
- Při rozporu JSONu se slovníkem se zobrazí oba návrhy. Import slovník potichu
  nepřepíše. Rozhodující je platné ID suroviny; název slouží pro kontrolu.
- Množství se ověřuje u každého nákupu. Zapamatované přiřazení nepřebírá
  automaticky starou velikost balení.
- Povolené převody využijí současné kg/g, l/ml a ks. Převody kusů na hmotnost
  vyžadují výslovné množství konkrétního balení; aplikace neodhaduje hustotu
  ani hmotnost kusu.
- Neznámou položku lze ponechat k pozdějšímu přiřazení nebo označit jako zboží
  mimo suroviny. Nepřiřazená položka nevstupuje do cen surovin a je viditelná
  v seznamu k dořešení. Nové suroviny se zakládají stávajícím postupem,
  nikoli automaticky z JSONu.
- Změna slovníku platí pro další importy. Historický řádek se opravuje samostatně.

### Kontrola nákupu

Import otevře editovatelný náhled. Stejný formulář umožní ruční zadání nákupu.

Cozy zkontroluje jednotky, množství, částky a součet dokladu. Zachová i drogerii
a jiné položky mimo receptury. Řádkové slevy zahrne do ceny položky; společnou
slevu uživatel přiřadí dotčeným řádkům, případně ji aplikace poměrně rozdělí
po výslovném potvrzení. Zaokrouhlení dokladu zůstane samostatné.

Opakované `import_id` nevytvoří druhý nákup. Shoda obchodu, data, čísla dokladu
a částky vyvolá kontrolu možné duplicity.

## Data, ceny a reporty

### Samostatný modul

Nový kontext `KitchenCosts` bude vlastnit nákupy, položky, slovník přiřazení,
ruční výchozí ceny a uložené reporty. Položky se napojí cizím klíčem na současné
`kitchen_ingredients`. Nová evidence zůstane oddělená od barových nákupů a skladu.

Uchová původní JSON a potvrzené údaje včetně množství, jednotky a ceny včetně
DPH. Potvrzené nákupy se opravují vytvořením náhradní verze; původní verze
zůstává dohledatelná a přestane vstupovat do nových výpočtů. Uložené reporty
se nemění.

### Výběr ceny

- Cena suroviny k datu jídla = součet cen / součet základních množství
  z potvrzených nákupů za 90 kalendářních dní končících datem jídla.
- Různé značky přiřazené stejné surovině vstupují do společného váženého průměru.
- Bez nákupu v tomto okně se použije poslední starší nákup s upozorněním.
- Bez jakéhokoli předchozího nákupu lze použít ruční cenu s datem platnosti,
  jasně označenou jako odhad. Budoucí nákup se pro minulý den nepoužije.
- Chybějící cena není nula. Zobrazuje se známý mezisoučet a stav
  **Neúplná kalkulace**.
- Výpočty používají `Decimal`; zaokrouhlení probíhá až při prezentaci částek.

### Report nákladů za období

Filtr od–do, nejvýše 366 dní, volitelně jedna rezervace. Rozhodují data
jednotlivých jídel, včetně příjezdových a odjezdových jídel.

Report použije současná pravidla počítání porcí a spotřeby: hlavní recept,
doplňky, výtěžnost receptur a samostatné dětské koeficienty pro snídaně a teplá
jídla. Zahrne dokončené pobyty; vynechá zrušené, smazané a pobyty bez stravy.

Zobrazí:

- celkové kalkulované náklady a počty porcí;
- rozpad podle rezervace, dne, typu jídla, receptu a suroviny;
- průměrný náklad na vydanou porci;
- použitá množství, ceny a jejich zdroj;
- chybějící ceny, receptury, neaktuální menu a další neúplné podklady.

Při uložení vznikne neměnný snapshot receptur, porcí, koeficientů, cen
a upozornění. Nový přepočet vytvoří další verzi. První výpočet minulého období
používá receptury dostupné v okamžiku výpočtu; dřívější neuložené verze receptur
nelze zpětně obnovit.

### Cena u receptu a historie cen

U každého receptu se zobrazí aktuální kalkulace dospělé porce a dětské porce
podle existujících koeficientů. Jde o cenu podle současné receptury a průměrných
nákupních cen, nikoli průměr skutečně vydaných porcí.

Detail suroviny nabídne historii nákupních cen, obchod, balení a trend ceny
za základní jednotku. Součástí bude přehled chybějících a zastaralých cen
— seznam toho, co doplnit jako další.

## Rozhodnutí

Všechna následující rozhodnutí byla potvrzena v chatu dne 2026-10-27:

| Oblast | Přijaté rozhodnutí |
| --- | --- |
| Čtení dokladů | ChatGPT v chatu, poté import JSONu; obrázky se v Cozy neukládají. |
| Napojení | Samostatný modul, více nákupních názvů na jedno stávající ID suroviny. |
| Potvrzování | Známé vazby předvyplnit, nové a konfliktní potvrdit, poté potvrdit celý nákup. |
| Výběr ceny | Vážený průměr podle množství za předchozích 90 dní k datu jídla. |
| DPH | Ceny včetně DPH. |
| Chybějící ceny | Poslední starší nákup s upozorněním; bez nákupu označená ruční cena, jinak neúplný výsledek. |
| Historie reportů | Ukládat neměnné výpočty; přepočet jako novou verzi. |
| Ostatní zboží | Uchovat mimo suroviny kvůli kontrole celého dokladu. |
| Cena porce | Dospělá i dětská podle stávajících koeficientů. |
| Výstupy | Pouze přehledy v Cozy; bez CSV a samostatného PDF v první verzi. |
| Ruční zadání | Ano, společný formulář pro ruční nákup a kontrolu importu. |

## Postup realizace

- [x] V novém vlákně ověřit aktuální `main`, související kontexty a tento plán.
- [x] Přidat samostatný kontext, migrace, omezení databáze a cenové výpočty.
  - [x] Kontext `KitchenCosts`, potvrzené nákupy a řádky, náhradní verze,
    datované ruční ceny, UUID a databázová omezení.
  - [x] Vážený průměr včetně dne jídla a 89 předchozích dní; starší nákup,
    ruční odhad, chybějící cena a ocenění stávajícího výpočtu spotřeby.
  - [x] Slovník přiřazení a datový model uložených reportů.
- [x] Připravit export katalogu, verzované JSON schéma, příklady a instrukce
  pro ChatGPT včetně baleného a váženého zboží a slev.
- [x] Přidat importní náhled, ruční zadání, potvrzování a verzování nákupů,
  slovník přiřazení a seznam položek k dořešení.
- [x] Přidat historii cen a aktuální kalkulace porcí u receptů.
- [x] Přidat reporty za období s rozpadem nákladů a neměnnými uloženými verzemi.
- [x] Doplnit administraci, PIN ochranu, testy a provozní dokumentaci.
- [ ] Ověřit několik skutečných účtenek a jedno víkendové menu.

Modul dostane vlastní administraci pod stávajícím PINem: nákupy/import,
přiřazení, historie cen a reporty. Do existujících receptů a surovin přibudou
odkazy a cenové údaje.

## Ověření a podmínky dokončení

Testy pokryjí zejména:

- dvě značky protlaku napojené na jednu surovinu, změnu balení a konfliktní návrh;
- vážené zboží, slevy, smíšenou účtenku a duplicitní import;
- vážený průměr podle množství, hranice 90 dní a zákaz použití budoucích cen;
- starší a ruční ceny, chybějící ceny a neúplné kalkulace;
- dětské porce, snídaně, doplňky a pobyt zasahující mimo období;
- neměnnost uloženého reportu po opravě nákupu nebo receptury;
- PIN ochranu, atomické potvrzení a souběžný import stejného nákupu.

Na skutečných dokladech ručně porovnat přepočet ceny za kg/l/ks a cenu jednoho
menu. Podle instrukcí repozitáře poběží testy standardně v CI; lokální spuštění
vyžaduje samostatný pokyn. Testy všech implementovaných částí jsou doplněné, lokálně nebyly
spuštěny; výsledky CI ověří uživatel.

## Nasazení a rizika

Nasazení přidá nové tabulky bez doplňování smyšlených historických cen.
První verze nevyžaduje OpenAI API klíč ani změnu ABRA. Hlavními riziky jsou
chybně přečtené množství, nejasná sleva, špatné přiřazení suroviny a neúplné
menu. Řeší je editovatelný náhled, výslovné potvrzení, kontrola součtů a viditelná
neúplnost výsledku. Nákupní cena není důkaz skutečné skladové spotřeby.

## Průběh a předání dalšímu chatu

- Hotovo: ověření proti čerstvě načtenému `origin/main` (`26f12f3`), datový
  základ z první etapy a navazující celý tok v administraci. Potvrzená
  rozhodnutí v tomto dokumentu zůstala zachovaná.
- Data: migrace `20261027120000` (nákupy, řádky, ruční ceny) a
  `20261027130000` (slovník, neměnné reporty). Opravy nákupů jsou náhradní
  verze; změna slovníku minulý řádek nepřepíše. Cenové zdroje jsou dohledatelné
  ve snapshotech; historické ceny a základní jednotky jsou chráněné.
- Import: verzované schéma, ukázka a instrukce jsou v `priv/kitchen_costs/`.
  Export katalogu i podkladů je dostupný z administrace pod PINem.
  Parser pouze připravuje náhled. Obrázky ani externí odkazy se nenačítají.
  Balíčky i vážené zboží používají explicitní celkové množství; konečné ceny
  jsou včetně DPH. Nejasné údaje lze v JSONu nechat null a doplnit v náhledu.
- Potvrzování: známé vazby se předvyplní, návrh JSONu zůstává viditelný.
  Každá surovina má výslovné potvrzení; změna ID ho zneplatní. Slovník se
  ukládá jen po samostatném souhlasu. Souběžná změna slovníku vyžaduje nový
  náhled a potvrzení. Poměrné rozdělení společné slevy probíhá výslovně,
  v haléřích; zbývající haléře se přiřazují v pořadí řádků. Zaokrouhlení
  dokladu zůstává zvlášť. Vratky a záporné položky tato verze nepodporuje.
- Ceny: 90 dní včetně dne jídla; poslední starší nákupní den s upozorněním,
  datovaný ruční odhad, jinak chybějící cena. Více nákupů v posledním starším
  dni se váží množstvím. Nulové normy nevyžadují cenu. V UI jsou historie,
  trend a aktuální dospělá/dětská porce pro oba stávající koeficienty.
- Reporty: období a rezervace, stejné skutečné porce jako nákupní seznam,
  hlavní recepty a doplňky. Rozpad podle rezervací, dat/jídel, receptů a surovin;
  zdrojové ceny a upozornění; uložení neměnného snapshotu a nový přepočet jako
  další verze. Původní receptury neuložených historických období se neobnovují.
- Testy: první etapa a nové soubory `kitchen_costs_import_test.exs`,
  `kitchen_cost_reports_test.exs`, `kitchen_costs_concurrency_test.exs`,
  `kitchen_costs_live_test.exs`. Zahrnují samostatná DB spojení pro souběh,
  PIN ochranu exportů a administrace, import → potvrzení → ceny → report,
  duplicity, slevy, hranice cen, dětské koeficienty, doplňky a neměnnost reportů.
- Ověření: kompilace aplikace s `--warnings-as-errors`, kompilace nových
  testovacích modulů bez spuštění testů a projektový formatter prošly.
  Lokálně je Elixir 1.20.4 / Erlang 29.1.2; přesně připnutý Erlang 29.1 není
  nainstalovaný, shoda formátování s CI proto není ověřená. Při původní
  implementaci lokální testy ani migrace spuštěny nebyly; výsledky CI ověří uživatel.
- Oprava při provozním ověřování: otevření nákupu padalo kvůli
  `Repo.get_by(..., archived_at: nil)`. Dotaz nyní používá explicitní
  `is_nil(m.archived_at)`. Dva cílené lokální regresní testy prošly: otevření
  prázdného formuláře a vyhledání vazby včetně vynechání archivovaných vazeb.
  Testovací příkaz: `PGUSER=elixir PGPASSWORD='' MIX_ENV=test mix test
  test/cozy_checkout/kitchen_costs_import_test.exs:7
  test/cozy_checkout_web/kitchen_costs_live_test.exs:25`. Celá sada lokálně neběžela.
- Navazující rozšíření: uživatel potvrdil funkčnost po opravě načítání
  formuláře; na jeho navazující žádost
  přibyl slovní autocomplete bez diakritiky (název, kategorie, poznámka)
  a výslovné založení nové suroviny přímo u řádku nákupu bez receptury.
  Tato úprava zachovává cenu, množství a jednotku rozepsaného nákupu; po výběru
  vyžaduje nové potvrzení vazby. Doplněné testy pro toto rozšíření nebyly
  lokálně spuštěny, výsledky CI ověří uživatel.
- Zbývá: ověřit CI a případné nálezy, provést skutečný import účtenek
  a ručně porovnat jednotkové ceny i náklad jednoho víkendového menu. Pro tento
  krok jsou potřeba skutečné doklady od uživatele. Nový autocomplete a zakládání
  surovin ještě čekají na ruční ověření. Provozní postup je v CATERING.md.
- Optimalizace cenového přehledu (schváleno uživatelem 2026-10-28): příčinou
  pomalého načítání bylo N+1 volání `price_for/2`. Na lokálním katalogu 174
  surovin bez nákupů vznikalo 697 SQL dotazů pro jedno načtení dat. Přehled
  nyní používá nejvýše čtyři dotazy včetně katalogu; sumy množství a cen se
  seskupují v SQL. Zdrojové řádky a uložené reporty se nemění. Otevření detailu
  načítá jen historii (nejvýše dva dotazy), uložení ruční ceny obnovuje jen
  příslušný řádek. Filtr kategorií se kombinuje s hledáním bez dalších SQL
  dotazů a zachovává se při otevření detailu. Stránkování ani migrace nepřibyly.
  Druhé lokální měření samotného načtení dat: 107,2 ms před úpravou a 21,4 ms
  po ní; nejde o měření celé stránky ani produkčních dat. Šest cílených testů
  v `kitchen_cost_price_summaries_test.exs` a `kitchen_cost_prices_live_test.exs`
  prošlo, včetně shody s jednotlivým cenovým výpočtem a počtu dotazů. Celá sada
  lokálně neběžela; výsledky CI ověří uživatel. Do `AGENTS.md` bylo na výslovný
  pokyn uživatele přidané pravidlo hlídat N+1, upozornit na něj a nechat si
  schválit efektivnější řešení.
- Nejbližší další krok: po ověření CI nasadit tuto větev do testovacího prostředí
  obvyklým postupem se spuštěním obou migrací. Pod PINem otevřít
  `/admin/kitchen-costs`, projít skutečný nákup a následně report za víkend.
  Do `main` zatím neslučovat; další opravy pokračují na stejné větvi a PR #55.
