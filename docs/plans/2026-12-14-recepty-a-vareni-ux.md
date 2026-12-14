# Recepty a vaření: jasný pracovní postup pro kuchaře

- Stav: **implementace v jedné větvi; čeká na CI a provozní přejímku**.
- Realizace: všechny softwarové etapy v jednom implementačním PR podle navazujícího zadání; návrhové PR #217 se automaticky nemerguje.
- Vytvořeno a aktualizováno: 14.12. 2026.
- Podklad: `origin/main`, commit `f9272f8aa9d9ae06053ac3639de4f73432356139`.
- Současný návod: [Recepty a režim vaření](../features/COOKING.md), [Stravování](../features/CATERING.md).
- Zadání: minimum jasných prvků; moderní mobilní a tabletové rozhraní, které při práci nepřekáží.
- [Klikací koncept](assets/recepty-vareni-koncept.html): přepínač ukázek otevírá
  start podání, vaření, kontrolu minutky a vědomé převzetí zlepšení.
  Jde o samostatný návrh s ilustračními daty a místním stavem, nikoli novou verzi aplikace.

## 1. Cíl a potvrzená rozhodnutí

Pomoci zkušenému kuchaři uvařit celé podání, tedy hlavní jídlo s přílohou,
ve správném pořadí a opakovatelně. Kuchař má vždy poznat, co dělat teď,
kolik čeho použít, co už běží a co vyžaduje kontrolu. Aplikace nemá vyžadovat
obsluhu po každém drobném pohybu ani slibovat přesnost, kterou podklady nemají.

| Oblast | Potvrzeno uživatelem 14.12. 2026 |
| --- | --- |
| Uživatel | Zkušený kuchař / profesionální provoz. |
| Zařízení | Mobil nebo tablet u pracovní plochy. |
| Rozsah vaření | Celé podání pro jednoho kuchaře. |
| Potvrzování | Potvrdit dokončení; u časovaného kroku spustit příslušnou minutku. |
| Opakovatelnost | Ladit vlastní množství, časy, teploty a poznámky. |
| Platnost změn | Pro všechny při dalším vaření, až po výslovném uložení do receptu. |

Následující audit a koncept zachycují původní návrh. Dodaná podoba a odchylky jsou v části 14; skutečný návod je v COOKING.md.

## 2. Rozsah a způsob auditu

Audit zahrnuje knihovnu, detail receptu, normy a přepočty, alternativní metody,
editor kroků, vstup z podání, sestavení plánu, čekání a vybavení, minutky,
obnovení vaření, dokončení a využití zkušeností při příštím vaření.
Zahrnuje i prázdné a chybové stavy, dostupnost na telefonu a dopady změn dat.

Základ tvoří čtení aktuální implementace, migrací, pilotních receptů a existujících
testů. Kód je důkazem chování, nikoli důkazem srozumitelnosti pro skutečného kuchaře.
Srovnání konkurence vychází z veřejných oficiálních produktových stránek načtených
14.12. 2026; nejsou to přihlášené provozní testy těchto produktů.
Výsledky místní prohlídky aplikace a její hranice jsou zaznamenány v závěru.

### Technické podklady

| Část | Zdroj |
| --- | --- |
| Knihovna a detail | `lib/cozy_checkout_web/live/recipe_live/{index,show}.{ex,html.heex}` |
| Editor postupu | `lib/cozy_checkout_web/live/recipe_live/procedure.ex` |
| Pracovní obrazovka | `lib/cozy_checkout_web/live/recipe_live/cook.ex` |
| Vaření a plánování | `lib/cozy_checkout/cooking.ex`, `lib/cozy_checkout/cooking/planner.ex` |
| Formát postupu a validace | `lib/cozy_checkout/recipes/procedure.ex` |
| Minutky, zvuk, displej | `assets/js/hooks/cooking_workspace.js` |
| Ochrana přístupu | `lib/cozy_checkout_web/admin_auth.ex` |
| Datový základ | `priv/repo/migrations/20261214120000_add_recipe_cooking.exs` |
| Importované postupy | `priv/recipes/cooking_pilot.json`, `recipes/{pilot_procedures,legacy_procedures}.ex` |
| Existující regrese | `test/cozy_checkout/cooking/`, `test/cozy_checkout_web/cooking_live_test.exs`, `test/browser/recipe_disclosure_test.py` |

## 3. Současný stav: co má smysl zachovat

- Přesné množství pochází ze stabilních řádků receptury, včetně dětských
  koeficientů, rozdělení mezi kroky a menší poslední várky.
- Hlavní jídlo a doplňky lze spustit jako společné podání; plán respektuje
  závislosti a vybavení pro jednoho kuchaře.
- Rozvařené vaření má vlastní serverový snímek. Úprava katalogu nerozbije probíhající práci.
- Minutka používá skutečný čas konce. Vypršení samo neoznačí jídlo za hotové.
- Jsou chráněny souběžné zápisy a převzetí ovládání; zůstává admin PIN.
- AI je pomoc při přípravě návrhu, není podmínkou vaření. Nepřepisuje normy automaticky.
- Importované a nevyzkoušené postupy mají rozlišený stav.
- Hromadné načítání metod a souhrnů už má test omezeného počtu SQL dotazů.
  V této části nebyl zjištěn důvod zavádět jiné řešení kvůli N+1.
- Dnešní oprava zachování rozbalených částí při LiveView aktualizacích se má zachovat.

Základ funkcí je už poměrně rozsáhlý. Největší přínos má změna priorit,
stavů a obsahu, který kuchař právě vidí.

## 4. Zjištění a jejich dopad

Priority: **P0** = může vést k chybnému pochopení běžící práce;
**P1** = zásadní překážka každodenního použití; **P2** = následné zlepšení.
Jde o expertní zjištění, ne o naměřenou četnost chyb uživatelů.

| Priorita | Ověřeno v implementaci | Dopad a navržená změna |
| --- | --- | --- |
| P0 | Globální `:pause` zmrazí minutky a `:resume` posune jejich konce. | Sporák ani trouba se nezastaví. Odchod z průvodce nesmí měnit reálný čas; globální Pauzu odstranit. |
| P0 | Krok nabízí zvlášť Začít, Hotovo, Teď čeká a Spustit minutku. Minutku lze spustit bez zahájení kroku. | Časovač, obsazení vybavení a stav kroku si mohou odporovat. Pro časované kroky spojit zahájení procesu a minutku do jedné atomické akce. |
| P0 | Replan přegeneruje množství i u zahájených/hotových kroků; původní hodnoty uloží jen do rozbalovací historie. | Kuchař na kartě uvidí jiné množství, než již použil. Aktivní/hotové kroky musí ukazovat původní množství, případné dorovnání musí být samostatné a odsouhlasené. |
| P1 | Na kartách dosud nedostupných kroků jsou aktivní akce; server je teprve odmítne obecnou chybou. | Rozhraní zve k nemožné akci. Nabízet dostupné akce; u blokovaného kroku uvést konkrétní důvod. |
| P1 | Režim Jeden krok bere první nedokončený krok ve fázi; doporučení Teď/Mezitím se vypočítává zvlášť nad celým plánem. | Zobrazený krok se může lišit od doporučení nebo být blokovaný. Jeden společný výběr aktuálního kroku pro kartu i plán. |
| P1 | Změnu fáze Připravit/Vařit/Vydat musí kuchař řídit ručně. Závislosti pracují nezávisle na této navigaci. | Další potřebná práce může zůstat v jiné fázi. Přípravu i výdej zahrnout do jednoho průchodu; fáze ponechat jako skupiny přehledu. |
| P1 | Prohlídka na 390 px potvrdila vodorovné přetékání spodní řady ovladačů. V lokálním výchozím vzhledu mají aktivní i ostatní fáze velmi podobné černé tlačítko. | Ovladače mizí za pravým okrajem a vybraný stav se obtížně čte. Snížit počet trvalých akcí a stav odlišit i sémanticky. |
| P1 | Teď/Mezitím/Potom opakuje názvy nad plnými kartami; návrhy pro čekání vyžadují další tlačítko. | Dvojí orientace, scrollování a další rozhodnutí. Jedna aktivní karta, během čekání nejvýše jeden dostupný návrh automaticky. |
| P1 | Každá minutka hned nabízí −1 min, +1 min, Pozastavit a Zrušit. | Ovladače převáží nad informací. Trvale zobrazit název a odpočet; úpravy po otevření konkrétní minutky. |
| P1 | Souhrnný stav receptu používá nejvyšší stav libovolné metody; start předvybere první metodu podle pořadí. | „Vyzkoušeno“ v seznamu nezaručuje vyzkoušený vybraný postup. Stav vždy vztáhnout ke konkrétní metodě. |
| P1 | Editor zadává práci, čekání, maximální čekání a minutku v sekundách; suroviny pomocí podílu 0–1, návaznosti maticí všech kroků. | Technická struktura přenáší model na kuchaře. Minuty/sekundy, množství a běžné pořadí jako výchozí. Pokročilé návaznosti na vyžádání. |
| P1 | Teplota a režim zařízení jsou jen volný text. `maximum` se validuje a ukládá, ale plán ani UI jej nepoužívají jako limit. | Nejde pohodlně porovnat a převzít změnu 150 → 160 °C. Existující pole maximálního čekání budí dojem funkce, která není dotažená. |
| P1 | Zkušenost je jeden text celé session; přenos jej připojí k receptu, čtení je v rozbalené části editoru. | Příští vaření zkušenost běžně neukáže; časy, množství ani postup se nezpřesní. Potřebujeme vazbu na krok a vědomé převzetí konkrétní změny. |
| P1 | Po 15 minutách bez uživatelské události může admin relace zamknout i při čekání a běžícím časovači. | Dlouhé pečení je běžná práce, ne nutně opuštění aplikace. Ověřit a navrhnout omezenou výjimku pro aktivní vaření při zachování PINu. |
| P1 | Zvuk se zapíná tlačítkem Vyzkoušet zvuk; stav není trvale patrný. Pozadí a zamčený telefon nemají spolehlivý alarm. | Kuchař potřebuje jasně poznat, zda slyšitelné upozornění funguje. Zvuk má mít viditelný stav; omezení sdělit u jeho aktivace. |
| P2 | Start opakuje přepočet porcí a vybavení bere ze všech metod receptu. Rozvařené plány jsou sbalené až před dalším startem. | Přebytečné nastavení a obtížný návrat. Dávku přenést, ukázat jen relevantní vybavení a nabídnout pokračování přímo u podání. |
| P2 | Vaření a editor používají jiné uspořádání společného layoutu než detail; pracovní pohled obsahuje běžnou administrativní navigaci. | Více vizuálního šumu a slabší návaznost. Zachovat společný vzhled, při vaření zmenšit navigaci na potřebné minimum. |

### Kvalita podkladů je součást UX

Ve třech pilotních receptech jsou skutečně neznámé časy:
Chilli sin carne má u obou metod dvě neznámé aktivní doby z pěti kroků;
Výpečky čtyři ze čtyř a Lasagne šest ze šesti.
Obecný import kopíruje celé zdrojové odstavce do návrhů, nevytváří z nich
automaticky kvalitní rozdělení na úkony. Přesná časová osa nad takovými daty
nemá být hlavní informace. Součástí zavedení musí být ruční úprava pilotních receptů.

## 5. Konkurence a použitelné principy

Veřejné produktové stránky byly dostupné a přečtené 14.12. 2026.
Tvrzení v druhém sloupci jsou deklarace výrobce. Doporučení v dalších sloupcích
jsou naše interpretace pro zkušeného kuchaře v tomto provozu.

| Produkt a zdroj | Doložené zaměření/funkce | Co převzít | Omezení přenosu |
| --- | --- | --- | --- |
| [Crouton](https://crouton.app/) | Přepočet receptu a více minutek spouštěných z kroků. | Minutka patří přímo k úkonu; množství je v kontextu zvolené dávky. | Deklarovaná funkce sama nedokládá koordinaci podání, vybavení nebo profesionálních várek. |
| [Paprika](https://www.paprikaapp.com/) | Cook mode se zaměřením na aktuální krok, hlasové akce a ponechání displeje zapnutého. | Silná hierarchie aktuálního úkonu a omezení dotyků. | Hlas v hlučné české kuchyni nemá být podmínkou ovládání. Funkce veřejné nabídky se mohou lišit podle platformy. |
| [Recipe Keeper](https://recipekeeperonline.com/) | Vlastní recepty napříč zařízeními, offline dostupnost a vedení přes Alexa; hlasový skill jen anglicky. | Snadný návrat k vlastnímu receptu a čitelnost bez závislosti na importu/AI. | Alexa není vhodný základ českého pracovního režimu; plný offline provoz je samostatná technická etapa. |
| [meez](https://www.getmeez.com/) | Sdílený aktuální recept, škálování dávek, standardy přípravy a materiály pro kuchyň. | Konkrétní dávka, zvolená metoda a jednoznačná platná podoba postupu. | Nepřenášet celý systém řízení více provozoven na pracovní obrazovku kuchaře. |
| [Apicbase](https://get.apicbase.com/recipe-management-software/) | Množství, postupy, porce a podrecepty v jednom datovém základu; centrální aktualizace. | Propojení norem a postupu, kontrolované změny pro další použití. | Cena, nákup, alergeny a administrativa nepotřebují být trvale na obrazovce vaření. |

Závěr pro návrh: kombinovat soustředění na aktuální úkon s profesionálně
správnou dávkou a opakovatelností. Nepřebírat počet funkcí ani tvrdit,
že veřejné weby prokázaly použitelnost konkrétního rozhraní v našem provozu.

## 6. Navržený uživatelský průchod

### 6.1 Najít a přečíst recept

Knihovna: hledání a čitelný řádek receptu. Celý název otevírá detail;
duplicitní Otevřít lze odstranit. Méně časté úpravy do nabídky receptu.
Filtr stavu postupu ponechat v dostupném filtru, nevystavovat celý výběr stále.
Stav uvádět jako „2 postupy · 1 vyzkoušený“, pokud se metody liší.

Detail: název, kompaktní dávka, zvolený způsob přípravy, suroviny a čitelný postup.
Primární akce **Vařit**; explicitní **Upravit recept** v nabídce otevře editor
s částmi Suroviny / Postup. Dnešní tlačítko **Postup**, které vede do editoru,
zrušit nebo přejmenovat na **Upravit postup**. Čtení a editace musí být rozeznatelné.

Porce ukázat např. „20 dospělých + 6 dětí“; po dotyku upravit v panelu.
Koeficient se běžně dědí z podání, nevyžaduje opakované zadávání.
Náklady, původní podklad a historie zůstávají dostupné mimo hlavní čtecí plochu.
Na mobilu nevkládat velkou kalkulačku před celý postup.

### 6.2 Spustit nebo obnovit celé podání

Z menu **Vařit podání** otevře krátký souhrn: hlavní jídlo a příloha,
počty, vybrané metody a případně čas výdeje. Jsou-li údaje kompletní,
následuje jediné **Začít vařit**. Jediná dostupná metoda nepotřebuje select.
Více metod se vybírá podle jejich názvu a vlastního stavu ověření.

Nastavení vybavení nabídnout jen pro zvolené metody. Paměť kapacity vybavení
je vhodné pozdější zlepšení; nesmí se zaměnit kapacita zařízení a počet porcí várky.
Není nutné před každým vařením vyplňovat čas výdeje.

Pokud už stejné podání vaření má, nabídnout nejprve **Pokračovat ve vaření**,
s počtem hotových kroků a poslední aktivitou. Nové vaření je sekundární volba;
opakované odeslání startu nesmí vytvořit duplicitu.
Ke spolehlivému rozlišení bude potřeba uložit zdrojové podání do session,
protože dnešní snapshot neobsahuje explicitní `booking_menu_item_id`.

Příloha bez postupu nesmí skončit obecným neúspěchem. Ukázat konkrétní část
a **Doplnit postup**; případné vědomé vynechání z průvodce jasně označit v souhrnu.
Návrh postupu smí být vařitelný s jedním stručným stavem **Nevyzkoušený postup**,
ale nevalidní závislosti nebo neexistující surovinové vazby start zablokují.
Otázka chybějícího množství nebo zásadního nejasného pokynu se řeší před startem,
ne sbaleným varováním, které kuchař snadno přehlédne.

### 6.3 Pracovní obrazovka

Na telefonu se zobrazí:

1. Kompaktní hlavička podání a dávky. Nabídka obsahuje návrat, tisk a nastavení.
2. Běžící minutky: název jídla/úkonu a odpočet; nejbližší kontrola jako první.
3. **Jedna hlavní karta** aktuálního kroku: jídlo, pořadí, pokyn, množství
   použitá v tomto kroku, potřebná teplota/režim a poznatelný výsledek.
4. Jedna hlavní akce odpovídající stavu kroku.
5. **Celý postup** otevře přehled pro rychlou orientaci, přepnutí nebo návrat.

Na tabletu zůstane stejná logika; vedle hlavní karty lze ponechat úzký přehled
podání s postupem a minutkami. Nevytvářet druhý typ ovládání.

Příklad běžné karty:

```text
Chilli + rýže                 20 dospělých + 6 dětí
Chilli · kontrola za 09:42

Rýže · krok 2 z 4
Zalijte a přiveďte k varu
Rýže 1,8 kg · voda 2,7 l
Přiklopte. Ztlumte na mírný var.

[ Spustit vaření · 12 min ]
Celý postup
```

Čísla jsou pouze ilustrace návrhu rozhraní, ne schválená norma receptu.
Skutečná karta bere množství z dávky a své várky, nikdy z náhodně napsaných čísel v textu.

### 6.4 Jednoznačné akce a stavy

| Situace | Hlavní akce a následek |
| --- | --- |
| Krátký manuální úkon | **Hotovo** označí dokončení. Předchozí Začít není povinné. |
| Manuální úkon s měřením práce | Volitelné zahájení v detailu; pro běžný průchod zůstává Hotovo. |
| Zahájení vaření/pečení s minutkou | **Spustit pečení · 25 min** atomicky založí běžící proces, obsadí vybavení a spustí minutku od tohoto okamžiku. Uživatel klepá až po skutečném vložení do trouby. |
| Probíhající pasivní proces | Karta zůstává v běžících procesech. Kuchař může přejít na dostupnou práci. Konec procesu potvrzuje **Hotovo**. |
| Vypršela kontrolní minutka | **Zkontrolovat** otevře příslušný krok. Poté **Hotovo** nebo **Ještě…** s volbou času; prodloužení nic samo nedokončí. |
| Blokovaný krok | Bez vykonatelného primárního tlačítka. Stručně např. „Nejdřív slijte brambory“ nebo „Čeká na troubu“. |
| Hotový krok | Sbalen v přehledu. **Vrátit dokončení** jen při slučitelných návaznostech. |
| Krok není potřeba | **Přeskočit krok** v nabídce; u závislých kroků ukázat konkrétní dopad před potvrzením. |

Je nutné rozlišit **připomenutí kontroly** a **očekávaný konec procesu**.
Pilotní chilli má např. čekání 25 minut a připomenutí za 10 minut.
Po 10 minutách je potřeba promíchat, nikoli automaticky dokončit celý krok.
U složeného kroku editor dovolí oddělit „přidat a promíchat“ od „dusit“;
tím zmizí potřeba technického tlačítka Teď čeká.
Neštěpit ale každý pohyb na zvláštní kartu: oddělit až změnu stavu práce nebo potřebu kontroly.

**Pouhé prohlížení kroku nemění jeho stav ani pořadí práce.** Doporučení se může
aktualizovat, ale nesmí samo přesunout kartu, kterou kuchař právě čte nebo upravuje.
Ruční úkon bez měření má v modelu nejvýše jednu aktivní pracovní pozornost;
pasivní procesy drží vybavení, nikoli ruce kuchaře.

### 6.5 Čekání a koordinace

Po spuštění pasivního procesu ukázat nejvýše jeden dostupný úkon s přesným názvem
jídla a množstvím. Pokud neexistuje, ponechat „Čekáme na kontrolu chilli za 09:42“
a odkaz na celý postup. Odstranit samostatné „Co stihnu během čekání?“ a duplicity
Teď/Mezitím/Potom. Návrh nesmí předpokládat neověřenou dobu práce nebo volné vybavení.

Kontrola po vypršení minutky dostane přednost v indikaci, ale nikdy sama
nedokončí ani nepřepne rozpracovaný krok. Více souběžných minutek má být
jednoznačně pojmenováno podle jídla, úkonu a při více várkách i čísla várky.
Den předem zůstává viditelná skupina plánu, ne přehlédnutý podkrok dnešní přípravy.

Odhad výdeje zobrazit jen jako orientační; u neznámých dob **Čas dokončení nelze určit**.
Nezobrazovat přesnou minutu jako slib a zároveň skrývat neurčitost ve sbaleném panelu.

### 6.6 Minutky, displej a přerušení

- Výchozí minutka ukazuje jen čitelný název a čas. Dotyk otevře změnu času,
  prodloužení a ukončení. Rozměr hlavních dotykových cílů alespoň 48 CSS px.
- Jednotlivou minutku lze výslovně pozastavit; stav **Pozastaveno** musí být patrný.
  Odchod z obrazovky, uzamčení displeje ani přerušení průvodce neposouvají deadline.
- Odstranit globální Pauzu. Návrat má prostě pokračovat podle skutečného času.
- Zapnutí zvuku vyžádá potřebnou interakci a krátce jej ověří. Stav Zvuk zapnut/vypnut
  musí být zjistitelný z ovladače. Neopakovat samostatnou nápovědu na každé kartě.
- Při první aktivaci zvuku stručně uvést omezení: upozornění vyžaduje aktivní stránku.
  Obnovení stránky nezaručuje zachování oprávnění pro přehrávání zvuku.
- Wake Lock zkusit po vědomém startu vaření, je-li podporovaný. Zamítnutí vaření neblokuje.
  Obnovení po návratu a uvolnění při konci ošetřit; nepředstírat zapnutý displej při selhání.
- PIN a dvanáctihodinová platnost zůstávají. Prověřit úzkou výjimku z patnáctiminutové
  nečinnosti jen pro ovládající zařízení s aktivním vařením a viditelnou stránkou.
  Žádná obecná změna zabezpečení administrace; čtení ani zásahy bez PINu nezpřístupňovat.
- Při výpadku spojení odpočty z již známých deadline pokračují místně. Jeden stav
  „Bez spojení“ vysvětluje, že potvrzení se teď neukládají. Bez fronty offline zápisů
  neukazovat neuložené dokončení jako úspěšné. Po návratu načíst serverový stav.

### 6.7 Zkušenost a lepší příští vaření

Z nabídky aktuálního kroku **Poznámka pro příště** otevře malý panel. Text se uloží
k tomuto kroku a vaření, s kontextem dávky, metody, várky a vybavení. V této chvíli
se hlavní recept nemění. Krátká poznámka musí být dosažitelná dvěma dotyky bez psaní.

Po posledním kroku **Dokončit vaření** uzavře práci. Poznámky nejsou povinný dotazník.
Existují-li zkušenosti nebo vědomé úpravy, zobrazí se **Zlepšení pro příště**:

| Příklad zjištění | Převzetí do receptu |
| --- | --- |
| „Při 150 °C bylo potřeba ještě 8 minut.“ | Navrhnout změnu očekávané doby pro tuto metodu, zobrazit původní a novou hodnotu. Neodvodit novou normu jen z prodloužené minutky. |
| „Vývar přilévat na dvakrát.“ | Upravit konkrétní pokyn a rozdělení existujícího řádku mezi kroky. |
| „Pro tuto dávku stačilo méně soli.“ | Otevřít návrh změny normy s jasnou základní dávkou a dopadem do budoucího nákupu/nákladů. |
| „V této GN maximálně 18 porcí.“ | Navrhnout kapacitu této metody a vybavení; ne aplikovat na všechny trouby. |

Kuchař označí změny a stiskne **Uložit změny do receptu**. Ostatní zkušenosti může
ponechat jen v historii vaření nebo uložit jako krátkou radu u konkrétního kroku.
Taková rada se příště zobrazí přímo u kroku; po zapracování ji už neopakovat vedle pokynu.
Nezakládat další hromadu univerzálních poznámek pod receptem.

Před uložením zkontrolovat aktuální revizi receptu; pokud mezitím někdo upravoval,
ukázat rozdíl a vyřešit konflikt. Převzetí musí být idempotentní. Již hotové a běžící
vaření zachová svou původní verzi, i když se recept právě zlepší.

Automaticky naměřený čas mezi kliknutími není ověřená doba přípravy:
kuchař mohl odběhnout. Ověření podmínit dávkou a vybavením, ne pouhým
přepnutím štítku na Vyzkoušeno. Změna ověřených parametrů musí jasně zrušit
nebo omezit původní platnost ověření; není důvod ji vydávat za znovu vyzkoušenou.

## 7. Jednodušší editor a pravidla dat

Editor má běžně zobrazit pořadí, pokyn a připojené suroviny. Detail jednoho kroku
otevře dobu, minutku, výsledek a potřebné vybavení. Pro ruční řazení je na dotyku
dostupné Přesunout; drag and drop není jediná cesta. Uložit je stále na dosah.
Neuložené změny chránit při odchodu, včetně běžného návratu z editoru.

- Doby zadávat v minutách a sekundách, ne výhradně v sekundách. Hodnotu 30 s
  nezobrazovat jako 1 min. Uložení může nadále používat sekundy.
- Vybrat surovinu a zadat použité množství pro základní dávku. Nabídnout **Vše zbývající**,
  při rozdělení ukázat „300 g z 1 kg; zbývá 700 g“. Interní podíly počítat přesně.
  Neopakovat všechny suroviny a všechny návaznosti u každého kroku.
- Zachovat stabilní ID řádku: stejnojmenné suroviny ve dvou řádcích nejsou zaměnitelné.
- Nový běžný krok navázat po předchozím. Výjimku Souběžně / Až po… zpřístupnit
  v rozšíření. Pouhá vizuální změna pořadí nesmí ponechat překvapivé skryté vazby.
- Teplotu, režim konvektomatu a případnou vlhkost zpřístupnit jako volitelná
  strukturovaná data s jednotkou a významem (teplota zařízení vs. jádra).
  Nevyplněné hodnoty nedopočítávat a nepřepisovat textovou instrukci odhadem.
- `maximum` buď dopracovat jako explicitní limit kontroly procesu s viditelným
  upozorněním, nebo jej pro nové úpravy skrýt. Neprovozovat prázdný příslib.
- Metody pojmenovat kuchařsky, např. Sporák / Konvektomat; zvolená výchozí metoda
  je explicitní. Varianta je nadále samostatný recept, nikoli synonymum metody.
- AI schovat mezi nástroje přípravy/importu. Při vaření nemá samostatné ovladače.
  Výsledek stále vyžaduje kontrolu a nezasahuje potichu do surovin.

### Doporučené změny modelu

| Oblast | Návrh a kompatibilita |
| --- | --- |
| Stav kroku | Rozlišit manuální práci, pasivní proces, kontrolu a dokončení. Atomická akce časovaného startu s ochranou dvojkliku a revize. Jedna serverová interpretace dostupnosti pro UI i příkazy. |
| Verze postupu | Zavést novou verzi dokumentu pro parametry a typ časované akce; migrace existujících dat má zachovat všechna ID a neznámé hodnoty. Staré snímky zůstávají čitelné. |
| Zkušenosti | Samostatné strukturované záznamy session/krok/metoda: text, případný návrh hodnoty a stav převzetí. Stávající texty zachovat jako historické zkušenosti bez smyšlené vazby na krok. |
| Historie receptu | Uchovat před/po a kontext u přijatých změn, včetně norem. Optimistické zamykání a návrat vytvářející novou revizi. |
| Zdroj vaření | Volitelná explicitní vazba na podání, návratový kontext a idempotentní start. Ruční vaření receptu funguje i bez podání. |
| Přeplánování | Zahájená/hotová práce drží původní materiál. Změny budoucí spotřeby vyžadují náhled; dorovnání není pouhý přepis již použitých čísel. |

Před implementací ověřit, které změny stačí přidat do současného JSON snapshotu
a které patří do samostatné tabulky. Použít Ecto migrace a stabilní UUID;
neslibovat zde definitivní databázové schéma bez ověření stavových scénářů.

## 8. Co zmizí z běžné obrazovky

| Dnešní prvek | Náhrada |
| --- | --- |
| Připravit / Vařit / Vydat jako povinná navigace | Jediný průchod; fáze ve skupinách celého postupu. |
| Teď, Mezitím, Potom nad kartami | Jedna hlavní karta a případná nabídka další práce při čekání. |
| Co stihnu během čekání? | Automatický dostupný návrh, jen když má smysl. |
| Začít + Hotovo + Teď čeká + minutka na jedné kartě | Jedna hlavní akce podle stavu a významu kroku. |
| Trvalé čtyři akce každé minutky | Název/čas; úpravy v detailu minutky. |
| Pauza celého vaření | Odchod a návrat se zachováním reálných časů. |
| Jeden krok / Celý postup jako dvě rovnocenná prostředí | Hlavní pracovní pohled a přehled otevřený na vyžádání. |
| Viditelný tisk, přepočet, zvukový test, wake lock a administrativní nabídky | Jedna nabídka nastavení; mimořádný problém viditelný u dotčené věci. |
| Podíl 0–1 a sekundy v editoru | Množství pro základní dávku a minuty/sekundy. |
| Dvojí uložení zkušenosti a přenos obecného textu do receptu | Poznámka ke kroku; následný výběr konkrétních změn pro příště. |

Minimum prvků neznamená minimum informací: množství, teplota, stav procesu
a potřebná kontrola se nesmějí schovat kvůli vizuální čistotě.

## 9. Etapy realizace

### A — Ověřit koncept na skutečném podání

- [ ] Upravit tři reprezentativní podklady: chilli s rýží, výpečky s přílohou,
  lasagne. Zvolit skutečně používané porce, zařízení a metody s kuchařem.
- [ ] Projít návrh běžného kroku, pasivního procesu, kontroly a dokončení.
- [ ] Ověřit níže uvedené scénáře na klikacím prototypu mobil/tablet.
- [ ] Potvrdit pravidla pro přepočet rozvařené dávky a přístup během dlouhého čekání.

### B — Sjednotit stavové chování a pracovní obrazovku (první funkční verze)

- [x] Jeden společný výpočet dostupného/aktuálního kroku; přesné důvody blokace.
- [x] Atomický start procesu s minutkou; konec vždy potvrzuje kuchař.
- [x] Odstranit globální zmrazení času, přidat správné přerušení a návrat.
- [x] Kompaktní start, přímé pokračování podání, hlavní karta a minutky.
- [x] Přehled celého postupu, dostupné dokončené kroky, správná čísla várek.
- [x] Stav spojení, zvuku, převzetí zařízení a ochrana proti dvojím akcím.
- [x] Zachovat PIN, snímky, přesné výpočty a dosavadní ochrany souběhu.

### C — Zjednodušit čtení a editaci receptu

- [x] Sjednotit čtecí detail, dávku a volbu metody; odlišit editaci.
- [x] Editor množství, časů, pořadí a volitelných parametrů; ochrana rozpracování.
- [ ] Kontrolovaný převod starších dokumentů; doplnění pilotních receptů kuchařem.

### D — Uzavřít cyklus zlepšování

- [x] Poznámka ke konkrétnímu kroku a dávce během vaření.
- [x] Návrhy změn po vaření, před/po, výběr a výslovné společné uložení.
- [x] Historie, konflikt revizí, jednorázové převzetí a zpřístupnění rady příště.
- [x] Oddělit změnu normy od pouhé dočasné odchylky nebo prodloužené minutky.

### E — Provozní ověření a zavedení

- [ ] Pilot na skutečném telefonu a tabletu během reálného podání.
- [ ] Ověřit dlouhé čekání, uspání, návrat, více minutek, větší dávku a výpadek sítě.
- [ ] Upravit obsah a hierarchii podle pozorovaných zaváhání, ne přidáváním nápověd.
- [x] Aktualizovat [COOKING.md](../features/COOKING.md) podle skutečně dodané podoby.

Odhad pracnosti dát až po etapě A a potvrzení rozsahu migrace/replanu.
Úprava hlavní obrazovky bez sjednocení stavů by nechala zásadní nejasnosti zachované.

## 10. Přejímka a měřitelné cíle

Následující jsou cíle pro ověření, nikoli naměřené výsledky auditu.
Porovnat současnou a navrženou verzi na stejném podání, ideálně se 3–5 kuchaři;
minimálně s hlavním kuchařem provozu. Bez nápovědy pozorovatele.

| Scénář | Kritérium |
| --- | --- |
| Start z kompletního menu | Nejvýše 2 hlavní potvrzení, bez opětovného vyplňování dávky. |
| Orientace po návratu k zařízení | Kuchař do 5 s určí, co běží, co dělat teď a co kontrolovat; bez otevření nápovědy. |
| Manuální úkon | Jedno klepnutí pro dokončení; žádný povinný Začít před ním. |
| Časovaný proces | Jedno klepnutí pro proces i minutku; dvojklik nezaloží druhý start ani neposune konec. |
| Kontrola vs. dokončení | Vypršení desetiminutové kontroly nezmění 25minutové dušení na hotový krok. |
| Hlavní jídlo a příloha | Návrh práce respektuje návaznosti i jednu obsazenou troubu; nepřeskakuje automaticky čtenou kartu. |
| Velká dávka | Zřetelné číslo várky a množství aktuální várky; žádné zaměnění s množstvím celého podání. |
| Přerušení a návrat | Čas na pozadí se počítá; návrat po termínu ukáže potřebnou kontrolu. |
| Přepočet po zahájení | Dosud použitá množství zůstávají čitelná a nezměněná, dorovnání explicitní. |
| Recept bez údajů | Žádná falešná nula, přesný odhad výdeje ani skrytě doplněná teplota. |
| Zkušenost | Poznámka dostupná nejvýše dvěma dotyky; po přijetí změny je příště správný pokyn přímo u kroku. |
| Konflikt a druhé zařízení | Čtení funguje; změny vyžadují převzetí a aktuální revizi. Jasná zpětná vazba bez tichého přepsání. |
| Přístupnost | 360/390 px mobil, tablet 768/1024 px, portrét/krajina, zvětšení textu 200 %, bez vodorovného scrollu; dostatečný kontrast a viditelné zaměření. |

Backendové regrese mají pokrýt stavový automat, deadline, idempotenci, návaznosti,
přepočty, snapshoty a převzetí změn. Browserové regrese mají ověřit hlavní průchod,
zachování otevřeného panelu/rozepsané poznámky při aktualizaci a při obnově spojení.
Nevytvářet testy jen pro počty dekorativních prvků nebo přesné znění všech popisků.
Skutečné uspání, alarm a ovládání s mokrými rukama ověřit na fyzických zařízeních.

## 11. Hranice první verze a rizika

Do této změny nepatří řízení více kuchařů, hlasové ovládání, automatické slučování
dietních základů, zásahy do skladu/mrazáku ani automatické přebírání AI změn.
Plný offline provoz a spolehlivé alarmy při zamčeném telefonu vyžadují další řešení.
Rady k výsledku mohou obsahovat fotku, pokud řeší konkrétní problém; galerie a videa
nemají být povinnou výbavou každého kroku.

Změna společné normy ovlivní budoucí nákup a kalkulace; dnešní katalog se používá
i pro opětovný přepočet minulého menu. Tento dopad musí být u změny normy jasně
uvedený. Již vydané doklady a finanční snapshoty se nemění. Samostatná změna
historického modelu kuchyňských kalkulací není součástí tohoto plánu.

Nasazení po etapách: nejprve kompatibilní čtení starých snímků, pak nově spouštěné
vaření s novým modelem, teprve poté případný převod metod. Rozvařené staré session
nesmějí ztratit časy, stavy ani množství; lze je nechat doběhnout ve starém režimu.
Návrat nesmí zahodit nové zkušenosti. Před změnou udělat standardní zálohu.

Na výkonu zachovat hromadné načítání. Poznámky, souhrny a historii nezjišťovat
samostatným SQL pro každou kartu; detail historie načítat na vyžádání.
Aktualizace místního odpočtu nepotřebuje každou půlsekundu serverový plán ani DB.
Pokud implementace odhalí skutečný N+1 problém, konkrétní efektivnější řešení
projednat podle `AGENTS.md`; tento audit žádnou takovou změnu neprovádí.

## 12. Otevřené provozní otázky

Tyto body neblokují posouzení směru, ale je třeba je uzavřít před související realizací:

1. Které konkrétní podání, velikost dávky a vybavení použijeme jako první pilot?
2. Jaké iOS/Android zařízení a prohlížeč jsou v kuchyni skutečně používány?
3. Má první verze během rozvařeného podání dovolit změnu porcí s výpočtem dorovnání,
   nebo ji dočasně omezit na dosud nezahájené vaření? Doporučení: dorovnání až po
   provozním ověření; nikdy nepřepsat hotovou práci pouhým přepočtem.
4. Je pro provoz přijatelný alarm jen při aktivní stránce? Pokud ne, potřebuje
   spolehlivé upozorňování samostatnou prioritu před pilotním nasazením.

## 13. Dosavadní postup a předání

- Místní prohlídka aktuální aplikace: Chromium, šířka 390 px a tablet 1024 px,
  lokální importované recepty, přihlášení PINem. Prošly knihovna, detail,
  editor, příprava a spuštění vaření, přepnutí fáze a režimu jednoho kroku.
  Bylo přímo reprodukováno blokované dokončení s obecnou chybou,
  spuštění minutky u dosud blokovaného kroku a zastavení odpočtu globální Pauzou.
  Přetékání telefonu a nesoulad doporučení s kartou byly viditelné v prohlížeči.
- [Současná obrazovka na mobilu](assets/vareni-soucasny-stav-mobil.png),
  [návrh na mobilu](assets/vareni-koncept-mobil.png),
  [návrh na tabletu](assets/vareni-koncept-tablet.png).
- Klikací koncept je zkrácený ilustrační průchod s pevnou dávkou. Ověřuje
  hierarchii a interakce, ne výpočty, skutečné dorovnání porcí, síťové výpadky,
  zabezpečení, fyzické alarmy nebo trvalé uložení receptu. Ukázka změny 25 → 33 min
  je samostatný příklad ručně potvrzeného zjištění, nikoli odhad z libovolné poznámky.
- Pro koncept ověřeno v Chromium: čtyři scénáře při rozměrech 360 × 800,
  390 × 844, 768 × 1024 a 1024 × 768 bez vodorovného přetékání; spuštění minutky,
  nabídka souběžné práce, poznámka ke kroku, ruční dokončení, převzetí změny,
  prodloužení kontroly a čtení celého postupu. Bez chyb JavaScriptu v těchto scénářích.
- Kontroly dokumentace: `mkdocs build --strict`, `git diff --check` a předepsaný
  `MIX_ENV=test mix format --check-formatted`. Sestavení současné aplikace a assetů
  bylo použito pro prohlídku. Backendové testy nebyly lokálně spouštěny;
  jejich výsledky ověří uživatel v CI. Reálné vaření a fyzická zařízení zůstávají
  přejímkou navrženou v tomto plánu.
- Hotovo: aktualizace podkladu na dnešní `main`, audit implementace a testů,
  porovnání pěti relevantních produktů a potvrzení hlavních požadavků uživatelem.
- Původní předání návrhu je překryté realizací v části 14. Zbývá CI a provozní pilot.
- Nejbližší provozní krok: posoudit dodanou pracovní kartu a časovaný proces proti konkrétnímu podání.
- Tento dokument zavádí plán; nemění aplikaci, databázové schéma ani pravidla pro agenty.


## 14. Implementace podle navazujícího zadání

- Ověřený rozdíl od auditu: aktuální `origin/main` stále odpovídal jeho podkladu
  `f9272f8`. Oprava rozbalovacích panelů z PR #216 je zachovaná.
- Zadání upřesnilo dodání všech softwarových etap najednou v jednom PR.
  Etapa A a E nejsou označené za skutečné vaření bez účasti provozu.
- B: společná dostupnost pro UI a příkazy, konkrétní blokace, atomický start
  časovaného kroku a jeho kontroly, jedna pracovní karta napříč fázemi, stabilní
  čtená karta, celý postup na jeden dotyk, vhodná práce při čekání, reálné deadline,
  viditelné spojení a nastavení zvuku. Dokončení procesu zruší jeho minutku;
  samotné vypršení jej nikdy nedokončí. Návrat zachovává časy i snímek.
- C: oddělené čtení a úpravy, kompaktní dávka, stav konkrétní metody, výslovně
  uložená výchozí metoda, množství pro základní dávku, minuty/sekundy a volitelné
  parametry. Nové kroky navazují po předchozím, běžné pořadí se při přesunu
  přepojí; pokročilé vazby se nemění bez výslovného rozhodnutí. Stabilní ID zůstala.
- D: poznámka ke kroku/dávce/várce, ručně zadaný návrh hodnoty, porovnání před/po,
  výběr a výslovné uložení, idempotence a kontrola revizí. Při konfliktu lze znovu
  porovnat aktuální hodnoty před dalším výběrem. Změna normy je pro konkrétní řádek
  základní dávky, ne pro náhodnou várku. Historie ukládá původ i výsledek;
  žádná zkušenost automaticky nemění recept nebo ověření.
- Přepočet rozvařené dávky je dočasně **zakázaný po zahájení práce**. Jde o
  doporučenou konzervativní variantu otázky 3, nikoli o hotový výpočet dorovnání.
- PIN a jeho časový limit se neoslabují. Výjimka pro dlouhé čekání zůstává
  provozním rozhodnutím; po zámku je nutné zadat PIN, zatímco časy pokračují.
- Bez nové migrace nebo konfigurace. Staré JSON dokumenty zůstávají čitelné,
  volitelná strukturovaná pole mají kompatibilní validaci. Staré session bez
  zdrojové normy nenabídnou návrh její změny. Historické texty zůstaly zachované.
- Nebyl zaveden dotaz na každou kartu, poznámku nebo tik. Souhrny a metody se
  načítají hromadně; porovnání aktuálních receptů je na výslovné vyžádání.
  Nebyl zjištěn nový N+1 problém vyžadující jiné řešení podle AGENTS.md.

### Technická přejímka

- Kompilace s kontrolou varování, sestavení assetů, projektový formatter,
  `mkdocs build --strict` a `git diff --check`.
- Chromium: 360 × 800, 390 × 844, 768 × 1024, 1024 × 768 a zvětšení textu 200 %
  bez vodorovného přetékání. Souběžné minutky, konkrétní blokace, vypršení bez
  dokončení, stabilní rozepsaná poznámka i po obnovení spojení, návrat se stejnými deadline,
  výběr rady i normy a další vaření s převzatými hodnotami. Původní snímek zůstal.
- Zachování rozbalovacích panelů ověřeno samostatnou regresí skutečného LiveView.
  Prohlížečové regrese jsou přidané do existující WebKit úlohy CI.
- Backendové regrese doplněné pro stav, opakování startu, souběh, normy,
  zákaz přepočtu po startu, revize, konflikt a opětovné porovnání, použití příště,
  výchozí metodu, zdroj podání a idempotentní start. Při původním předání lokálně
  nespuštěné. Následné CI mělo 1 selhání z 1 697 testů: změna výchozí metody
  nezvýšila revizi receptu. Ecto vynechalo UPDATE prázdného changesetu; samotný
  optimistický zámek jej nevynucuje. Opraveno pomocí `force: true` u revizních
  zápisů pro uložení, archivaci i volbu výchozí metody, bez změny počtu dotazů
  na jednotlivé karty. Pád byl reprodukován a následně prošlo 75 souvisejících
  místních testů včetně nových regresí všech tří cest. Zbytek a WebKit ověří
  uživatel v CI; na nové dokončení CI se nečeká a stav se nepolluje.
- [Dodaná obrazovka na mobilu](assets/vareni-implementace-mobil.png),
  [na tabletu](assets/vareni-implementace-tablet.png): izolovaná testovací data,
  nikoli doklad ověřených norem nebo skutečného vaření.

### Provozní přejímka zůstává otevřená

Vybrat skutečné podání, dávku a vybavení, upravit tři reprezentativní recepty
s kuchařem a projít scénáře části 10 na používaném telefonu a tabletu.
Časy, teploty ani gramáže se z konceptu nepřevzaly. Ověřit uspání, slyšitelnost,
síť, dlouhé čekání přes limit PINu, velké várky a ovládání během práce.
Otázky části 12 zůstávají viditelné; zákaz přepočtu po zahájení je bezpečné
prozatímní pravidlo, nikoli odpověď na provozní potřebu dorovnání.
