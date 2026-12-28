# Stravování a kuchyň

## Stravování rezervací

V rezervaci lze vybrat **Stravování nevyplněno**, **Bez stravy**, **Polopenze**
nebo **Plná penze**. Původní rezervace a rezervace z iCal importu zůstávají
nevyplněné. Pro penzi je potřeba zadat datum odjezdu, dospělé a děti ke
stravování (včetně nul) a první/poslední jídlo v den příjezdu/odjezdu.
Polopenze zahrnuje snídani a večeři. Jeden režim a stejné počty platí pro celý pobyt.
Přepnutí na bez stravy nebo nevyplněno odstraní původní údaje o porcích a hranicích jídel.

Detail rezervace, týdenní plánovač i tisk počítají skutečné porce pro každé jídlo
samostatně, včetně posledního jídla v den odjezdu. Počty jsou nezávislé na faktuře,
obsazenosti a textu menu; dětské porce se zde nezmenšují koeficientem.
Například pátek–neděle, večeře–snídaně, 10 dospělých a 5 dětí s plnou penzí
znamená 15 pátečních večeří, 15 sobotních snídaní/obědů/večeří a 15 nedělních snídaní.

Zrušené a smazané rezervace se nepočítají; dokončené zůstávají v historii.
Nevyplněné rezervace jsou uvedeny v upozornění s odkazem na doplnění a součty
příslušných dnů jsou označené jako neúplné. Receptury, přepočty spotřeby a nákup
popisují další části tohoto návodu. Smíšené režimy a denní výjimky zatím
implementované nejsou.

## Varianty menu a jídelníčky skupin

V **Meal Planner → Varianty menu** jsou menu pro celý pobyt. Přehled umožňuje
hledat podle názvu menu i připojených receptů a filtrovat délku, penzi a stav.
**Připravené** menu má hlavní recept v každém podání, žádné archivované recepty
ani původní položky čekající na kontrolu. Koncepty ukazují počet chybějících
podání; nevyřešené nebo archivované odkazy mají stav **K dořešení**.
Obsah po dnech otevřete najetím, zaměřením klávesnicí nebo kliknutím na
**Obsah menu**. Kliknutí náhled ponechá rozbalený. **Duplikovat** vytvoří vlastní
sestavu; **Archivovat** je v nabídce Další. **Přiřadit pobytu** zachová kontext
aktuální rezervace, případně nabídne vyhledávání vhodného pobytu.

V **Nové menu / Upravit** nastavte název, počet dnů včetně příjezdu a odjezdu
(3 dny = 2 noci), penzi a první/poslední jídlo. Podporovaný rozsah je 1–366 dnů.
**Aktualizovat rozpis podle nastavení** zachová odkazy na shodném dni a podání.
Před odstraněním vyplněných podání ukáže jejich původní i výslednou podobu
k potvrzení. Po změně nastavení je potřeba rozpis aktualizovat.

Snídaně jsou v editoru, náhledech menu i menu pobytu ve výchozím stavu skryté.
Přepínač **Zobrazit a upravit snídaně** je zpřístupní pro kontrolu a změny
(v přehledu **Zobrazit snídaně v náhledech**). Nové snídaně dostanou automaticky
aktivní recept **Snídaňový bufet**; existující vlastní výběr se zachová.
Skrytí nic nemaže, nemění poznámky ani výpočet surovin. Kopírování dne při
skrytých snídaních mění jen ostatní podání. Plánovač a tisk dál obsahují celý rozpis.

Názvy jídel se nepíšou. Aktivujte oblast hlavního receptu/bufetu nebo doplňků
a vyberte recept z knihovny. Na desktopu lze recept také přetáhnout na označený
cíl; knihovna zůstává beze změny. Vyhledávání ignoruje velikost písmen a
diakritiku, vrací stránky po 30 receptech a nabízí **Další recepty**.
**Suroviny** zobrazí základní dávku. Na mobilu otevřou knihovnu tlačítka
**Přidat / Vyměnit recept**; jde ji zavřít i klávesou Escape.

Hlavní recept může zahrnovat přílohu; samostatná příloha není povinná. Doplňky
jsou v explicitním pořadí a počítají se pro stejné porce jako hlavní jídlo.
Jeden recept nesmí být v jednom podání dvakrát. Šipky mění pořadí doplňků.
Editor používá kompaktní řádky a ikonové akce. Jejich význam ukáže najetí
kurzorem; tlačítka mají i popisky pro čtečky obrazovky. Tužka mění hlavní
recept, křížek ho odebere, ikona doplňků přidá další recept a šipky mění pořadí.
Poznámka je ve výchozím stavu sbalená za ikonou bubliny; u vyplněné poznámky
je ikona zvýrazněná. Zavření poznámky zachová i rozepsaný text. Poznámka podání
je samostatná, neodpojuje recepty a neovlivňuje spotřebu.
Aktivní podání lze kopírovat nebo přesunout na vybraný den/jídlo. Kopie celého
dne respektuje podání dostupná v cílovém dni. Hlavní recept aktivní snídaně lze
použít pro všechny snídaně. Přepsání vyplněných podání vyžaduje potvrzení dopadu.
**Vrátit poslední změnu** vrací neuložené úpravy (nejvýše posledních 20 kroků).

**Uložit menu** uloží nastavení i všechny vazby v jedné transakci s kontrolou
souběžných změn. Lze uložit i rozpracované menu bez hlavních receptů; nelze ho
nově přiřadit. **Zrušit** nic neukládá. Při odchodu s neuloženými změnami se
prohlížeč zeptá na jejich zahození. Starší jednodenní textové šablony zůstávají
samostatné a nevyplňují receptové menu.

**Import výchozích podkladů → Přidat varianty z podkladové tabulky** načte devět
variant z `priv/menu_variants/drive_reference.json`. Existující názvy včetně
archivovaných se přeskočí. Přesné názvy se propojí s aktivními recepty;
neshody vyžadují kontrolu v editoru. Opakování nic nepřepisuje, včetně již
zkontrolovaných položek. Drive se nemění a při běžném provozu není potřeba.

Migrace `20261102110000_add_recipe_menu_review` doplňuje poznámky a kontrolu
původních položek do šablon i menu pobytů. Zachová všechny existující vazby
a původní texty. Doplní jen přesné shody do chybějících vazeb; rozporné nebo
neúplné položky zůstanou nevyřešené. Editor ukáže původní text vedle současných
receptů. Zkontrolujte i přílohy: „s rýží“ v názvu není důkaz rýže v receptu.
Potvrzení **Výběr jsem zkontroloval/a** výslovně odstraní nevybrané původní
položky z dalšího zobrazení a výpočtů. Původní text se nemění na poznámku.
Bez kontroly je nákup označen jako částečný a uvádí původní text k opravě.

Ze seznamu rezervací otevřete **Vytvořit menu / Upravit menu**. Návrat zachová
hledání, filtry a stránkování. Jedna rezervace má jedno menu pro celou skupinu.
Začněte vhodným standardním menu nebo akcí **Vytvořit vlastní**. Vlastní menu
nevyžaduje název a nevytváří standardní variantu. Termín, penze a hranice jídel
se přebírají z rezervace; vlastní rozpis lze připravovat i před zadáním počtů osob.
Nové snídaně přebírají výchozí bufet, pokud je dostupný.

Hlavním obsahem je rozpis po dnech. U receptu použijte tužku pro výměnu,
**Přidat chod** pro další recept. Další chody lze vyměnit, odebrat a seřadit
šipkami i na mobilu. Silvestrovská večeře s několika chody zůstává jediným
podáním pro stejný počet strávníků. Poznámky jsou volitelné a standardně sbalené.
**Uložit** uloží celý pobyt atomicky; **Zrušit** změny zahodí. Odchod s neuloženými
změnami vyžaduje potvrzení. Samotné otevření nebo rozpracování menu nic neukládá.
Rozpracované menu lze uložit; seznam ukáže počet chybějících jídel. Vyplněné
části se projeví v kuchyni a nákupu, chybějící pokrytí zůstane viditelné i v tisku.

**Použít jiné menu** je vedlejší akce s náhledem a kontrolou souběžných změn.
Přiřazený jídelníček je samostatná sestava odkazů na recepty, nikoli kopie receptur.
Pozdější úprava nebo archivace varianty ho nepřepíše. Ruční úpravy chrání příznak
na podání; pro jejich nahrazení nejdřív výslovně použijte **Povolit přepsání**.
Původní textové položky nadále vyžadují kontrolu v editoru.

Po změně termínu, penze nebo prvního/posledního jídla se menu označí
**Zkontrolovat rozpis**. Přes **Upravit rozpis** se jídla navrhnou podle relativního
dne pobytu a typu podání na nová data. Recepty, chody, poznámky, ochrana ručních
úprav i ID zachovaných podání zůstávají. Nová podání budou prázdná, snídaně
s výchozím bufetem. Odstranění vyplněných podání vyžaduje výslovné potvrzení.
Do uložení zkontrolovaného rozpisu kuchyně neaktuální menu nepoužívá.
Změna počtů osob porce přepočítá rovnou bez změn receptů. Souběžné uložení menu,
úprava podání, povolení přepsání nebo změna pobytu zneplatní starší návrh;
rozpracovaný obsah při odmítnutí uložení zůstane v editoru.

Plánovač i tisk zobrazují každou skupinu zvlášť, včetně odjezdové snídaně.
Celkové porce již zahrnují jednotlivé skupiny; nesčítejte je znovu. Přehled diet
a alergií je dostupný i na mobilu. Nákup a spotřeba používají všechny vybrané
recepty. Uložený nákup obnovte přepočtem; zahájené vaření zachovává svůj snapshot.

Migrace `20261216130000_allow_custom_booking_menus` umožňuje vlastní menu bez
zdrojové varianty a přidává společnou verzi pro zápisy. Původní data zachovává.
Po založení vlastních menu nelze vrátit starý kód ani obnovit povinný zdroj bez
vyřešení těchto záznamů; zpětná migrace jejich ztrátu odmítne. Konfigurace se nemění.

Původní **Společné menu**, jeho editor a **Šablony textů jídel** jsou vyřazené
z rozhraní i tisku. Plánuje se výhradně přes menu jednotlivých rezervací a
varianty menu z receptů. Historické záznamy původního plánu a textových šablon
zůstávají v databázi beze změny; do přehledu se nezobrazují.

## Receptury a suroviny

V **Meal Planner → Recepty a suroviny** je knihovna receptů s hledáním bez diakritiky,
katalog surovin a přepočet pro dospělé a děti. Přímo v seznamu otevřete
**Náhled surovin** najetím, zaměřením klávesnicí nebo kliknutím; kliknutí ho
ponechá rozbalený. Ukáže názvy, množství a poznámky surovin pro základní dávku
bez přechodu na detail a bez dalšího dotazu do databáze. U receptu se zadává počet porcí z jedné
dávky a množství všech surovin na tuto dávku. Formulář umožňuje přidávat a odebírat
suroviny přímo v receptu, upravit zdroj či odkaz a uchovat poznámky k pracovním odhadům.

U receptu lze ručně vybrat jeden z 15 piktogramů nebo **Bez piktogramu**.
Výběr je v úpravě receptu; žádný symbol se neodvozuje z názvu ani ze surovin.
Existující i nové recepty začínají bez něj. Symbol se ukáže v seznamu a detailu
receptu i při výběru hlavního receptu v menu. Sadu tvoří lokální SVG pro
běžná jídla v katalogu: drůbež, hovězí, vepřové, mleté maso, polévka, luštěniny,
zelenina, těstoviny, rýže, brambory, knedlíky, sladká jídla, omáčky, wok a bufet.
Migrace `20261102120000_add_recipe_pictograms` přidává volitelné pole;
není potřeba generovací služba ani nová konfigurace.

Migrace `20261021210000` automaticky načte verzovaný snímek tabulky z
`priv/recipes/drive_reference.json`: **56 receptur, 172 surovin a 600 řádků receptur**.
Zachovává dávky, množství, jednotky, kategorie, zdroje, poznámky i údaje o nákupním
balení. Google Sheets nijak nemění a aplikace na jejich dostupnosti nezávisí.
Vzorce jsou převzaté jako vypočtené hodnoty ke dni snímku; například odvozené
suroviny lasagní se později nepřepočítávají podle jiné receptury automaticky.
Import proběhne při nasazení a spuštění migrací, žádné ruční kopírování v UI není nutné.

Recepty vybírejte přímo v editoru menu nebo přes **Upravit jídlo** v menu
rezervace. Oba používají stejný výběr a atomické uložení. Staré odkazy na
editor vazeb šablony přesměrují do editoru menu. U pobytu odkaz na recepty
otevírá detail spotřeby s přechodem k editaci daného podání.

Změna sestavy šablony se do již přiřazených pobytů automaticky nepřenáší.
**Změna samotného názvu nebo surovin receptu se projeví při dalším načtení
všude, také u minulých dat.** Neoznačí podání za ručně upravené. Archivované
recepty zůstávají použitelné ve stávajících vazbách a nákupu, nelze je však
nově vybrat. Menu s archivovaným receptem se musí před novým přiřazením
opravit; jeho duplikace zůstane konceptem s upozorněním. Přejmenování receptu
nevyvolává falešné hlášení chybějícího doplňku u zkontrolovaných podání.
Neukládají se verze receptur k menu ani evidence vydaných jídel.

**Porce dětí** nastavují samostatně koeficient pro teplá jídla a snídaně, obojí
výchozí **70 %** podle tabulky. Počet porcí pro výdej je stále dospělí + děti.
Suroviny používají `(dospělí + děti × koeficient) / porcí v dávce`.
Převádí se pouze g na kg a ml na l; kusy, hmotnost a objem se vzájemně nepřevádějí.
Používané surovině nelze změnit základní jednotku. Výpočet používá aktuální receptury
a přesná desetinná čísla, zaokrouhluje se až zobrazení. Není to historická kalkulace ceny.
Nákupní seznam a balení popisuje následující část; rezervy a sklad se zde nepoužívají.

Testy pokrývají úplnost importu, receptury a suroviny, přepočty, ochranu při
souběžných úpravách, vazby variant a rezervací i ovládání knihovny přes LiveView.
Testy standardně spouští GitHub CI podle `AGENTS.md`.


## Nákup pro kuchyň

Otevřete **Meal Planner → Nákupní seznam**, případně **Nákup pro pobyt** v detailu
rezervace. Výchozí období je nejbližší pátek až neděle. Nastavte první a poslední
den (včetně) a vyberte jednu skupinu nebo všechny skupiny. Období může mít až 366 dnů.
Odkaz zachovává období i skupinu a lze ho uložit do záložek.

Pro nákup bez pobytu otevřete **Menu z receptů → Nákupní seznam** u uloženého menu.
Zadejte společný počet dospělých a dětí (nezáporná celá čísla, alespoň jedna osoba)
a zvolte **Zobrazit nákup**. Výpočet zahrne všechny dny, hlavní recepty i doplňky
menu se stávajícími dětskými koeficienty. Nevyžaduje termín a nezakládá rezervaci;
použití surovin ukazuje jako **Den 1**, **Den 2** atd. K dispozici jsou stejné
filtry, vyřazení receptů, balení, dočasné odškrtávání i PDF tisk. Odkaz zachovává
menu a počty osob. Tlačítkem **Uložit seznam** jej uložíte mezi ostatní nákupy,
včetně platného odškrtnutí a vyřazených receptů. Uložený seznam uchová název menu,
počty osob a dny menu bez termínu či vazby na pobyt. Lze jej později upravovat,
přidávat položky a poznámky, sdílet, tisknout a archivovat stejně jako nákup z pobytů.
Změny menu a receptů uložený obsah nepřepisují; **Aktuální výpočet** otevře nový
přepočet původního menu pro uložené počty osob. Pokud se podklady změní ještě před
uložením, aplikace požádá o kontrolu nového výpočtu.

Seznam sčítá aktuální recepty hlavních chodů i doplňků všech skutečně podávaných
jídel. Respektuje příjezd, odjezd, penzi a samostatné dětské koeficienty pro
teplá jídla a snídaně. **Na co surovinu potřebujete?** rozbalí množství podle
receptů, konkrétního jídla, data a skupiny. Odkaz na recept otevře kalkulačku se
stejným počtem dospělých a dětí i koeficientem jako v daném jídle.

Primární množství je určeno k nákupu; přesná spotřeba zůstává viditelná pod ním.
Pro způsob **Sezona / Na celé období** se až po celkovém součtu zaokrouhlí počet
balení nahoru: `ROUNDUP(ROUND(spotřeba / balení; 10); 0)`, stejně jako v tabulce.
Volitelná velikost balení je v základní jednotce suroviny (kg/l/ks). **Průběžně**
se zobrazuje samostatně jako spotřeba pro zvolené období, bez sezonního
zaokrouhlování balení. Kusy k nákupu se zaokrouhlují nahoru na celé kusy.
Způsob nákupu a velikost balení lze změnit přímo u položky nebo v katalogu surovin.
Bez rezervy a bez odečítání skladu; modul nezakládá skladové ani finanční doklady.

Chybějící stravování, menu, recepty, doplňky nebo nákupní nastavení jsou viditelné
v upozornění s odkazem na opravu. Menu po změně termínu či penze se nezapočítá,
dokud není znovu potvrzené. Zrušené, odstraněné a výslovně nestravované pobyty
jsou vynechány. Po opravě podkladů použijte **Přepočítat z aktuálního menu**.
Pokud je vybraná rezervace nově nedostupná, starý seznam se již nezobrazí.

Zaškrtnutím označte suroviny, které už máte doma. Zaškrtnutí platí pouze během
otevření stránky pro konkrétní období a skupinu; přežije hledání, ale zavřením
nebo obnovením stránky se zruší. Změna množství, balení nebo zdrojů položky
její zaškrtnutí také zruší. **Tisk jen nezaškrtnutých** vynechá označené položky
a respektuje aktuální hledání, kategorii i způsob nákupu. Tisk zachovává
upozornění na neúplné podklady a při prázdném výběru zobrazí vysvětlení.
**Tisk celého seznamu** zahrnuje všechny položky zvoleného období a
skupiny, včetně upozornění; vyhledávací filtry se do tisku nepřenášejí.
**Tisk podle filtru** zachovává filtr a zahrnuje i zaškrtnuté položky.
Všechny tři varianty otevírají hotové PDF na A4 se dvěma pevnými sloupci.
Položky se řadí po dvojicích zleva doprava v rámci kategorií, stejně jako
v původním kompaktním tisku. PDF vytiskněte tlačítkem v prohlížeči PDF;
tisk už nepřepíná HTML aplikace do tiskového režimu. Původní seznam i jeho
zaškrtnutí zůstávají otevřené. Vyřazené recepty se do PDF předávají společně
s výběrem; pro novější podklady otevřete nové PDF. Starší odkazy na HTML
náhled zůstávají dostupné a nabízejí otevření PDF k tisku.

### Uložené a upravitelné seznamy

**Uložit seznam** vytvoří samostatnou kopii celého zvoleného období a skupiny.
Převezme vyřazené recepty a platné odškrtnutí; hledání, kategorie ani způsob
nákupu obsah neomezují. Změní-li se podklady před uložením, výpočet se obnoví
a požádá o novou kontrolu. Opakování vytvoření používá stejný token proti
zdvojení. Pozdější změny menu, porcí, pobytů i katalogu uložená data nepřepíšou.

V **Uložených seznamech** najdete aktivní seznamy, hledání podle názvu a přepínač
archivovaných. Detail začíná pohledem **K nákupu**, **Vše** zahrne i vyřízené.
Checkbox se ukládá ihned a platí i po obnovení nebo otevření na jiném zařízení.
Tužka u množství otevře přímo v řádku formulář množství a vlastní poznámky
(nejvýše 1 000 znaků). **Uložit** jej zavře; **Zrušit** zahodí rozepsané úpravy.
Povolená je desetinná čárka, kg/g, l/ml a celé ks podle původní základní jednotky.
Množství musí být kladné. Úprava množství vrátí řádek do nákupu, samotná změna
poznámky vyřízený stav ponechá. Ruční množství se znovu nezaokrouhluje na balení.

**Odebrat** položku schová a nabídne **Vrátit**. Odebrané jsou dostupné i po
obnovení přes přepínač pohledu. Vrácení zachová množství, poznámku a vyřízení.
**Přidat položku** otevře formulář přímo v seznamu pod hledáním a přepínačem
pohledu. Hledá ve společném katalogu bez diakritiky. Po přidání se formulář zavře,
vyhledávání se vyprázdní, otevře se **K nákupu** a stránka ukáže novou položku.
**+ Nová surovina** předvyplní hledaný název. Ve stejném formuláři se doplní
základní jednotka a vyhledávatelná kategorie (včetně založení kategorie). **Vytvořit a přidat** uloží surovinu i položku v jedné
transakci. Surovina je pak dostupná i v receptech. Existující či odebrané položky
se nesčítají: nabídne se jejich úprava nebo vrácení. Archivované suroviny se
neobnovují automaticky. Vlastní poznámka se nepřenáší do katalogu.

**Podklady a další akce** obsahují původní rozsah, vyřazené recepty, přejmenování,
archivaci a návrat na **Aktuální výpočet**. Původní doporučení a zdroje receptů,
jídel a skupin jsou u řádku v **Použití a úpravy**. Archivovaný seznam lze obnovit.
Upozornění na neúplné podklady se zachovávají. Nevypočtené množství zůstává
**Doplnit množství** a nelze je odškrtnout před ručním doplněním.

**Tisk** vytváří PDF pouze z uložených dat, s upraveným množstvím a poznámkami.
Standardně tiskne K nákupu; **Tisk celého seznamu** zahrne vyřízené. Odebrané se
netisknou. Zachovává dvě kolony, kategorie a upozornění na neúplnost.

Při souběžné úpravě se novější změna nepřepíše. Detail načte aktuální data,
rozepsaný návrh množství a poznámky zachová a umožní vědomé nové uložení.
Ostatní zařízení změny uvidí po obnovení stránky. Offline zápisy se nefrontují;
přerušené spojení ve formuláři znamená, že změna není potvrzená.

Nasazení vyžaduje migraci `20261217120000_create_saved_shopping_lists`, která
přidá dvě tabulky; původní živý výpočet nic nemigruje. Nová konfigurace ani
secrets nejsou potřeba. HTML i PDF zůstávají za admin PINem. Seznam nezapisuje
do skladu, mrazáku ani finančních dokladů. Při návratu ke staré verzi aplikace
nové tabulky zachovejte, jinak přijdete o uložené nákupy.

### Snídaňový bufet pro první víkend

Migrace `20261021220000` přidá upravitelný recept **Snídaňový bufet** a propojí
stejnojmenné snídaně ve variantách i uložených menu, pokud ještě recept nemají.
Existující vlastní recept ani explicitní vazby nepřepíše. Původní list Bufet
obsahoval pouze názvy a jednotky; uživatel schválil doplnění rozumných pracovních
odhadů pro první vyzkoušení. Tyto hodnoty proto nejsou vydávány za množství z tabulky.

Na jednu dospělou snídani: marmeláda 20 g, med 5 g, cereálie 30 g, čaj 1 sáček,
káva 8 g, kakao 5 g, mléko 150 ml, máslo 15 g a pečivo 2 ks. Snídaňový dětský
koeficient se uplatní samostatně. Normy jsou v `priv/recipes/breakfast_buffet.json`.
Před prvním víkendem je zkontrolujte přes **Upravit normy bufetu**; nepoužívané
položky lze nastavit na 0, další suroviny přidat běžným formulářem receptu.

## Nákupy a kalkulované náklady surovin

V **Stravování → Nákupy a ceny** otevřete **Načíst ceny z účtenky**.
Stejné horní menu **Podklady a historie / Načíst ceny z účtenky / Ceny a ruční
odhady / Reporty nákladů** zůstává na všech stránkách včetně detailů a označuje
aktivní část. Doplňující vysvětlení jsou pod informační ikonou; balení a
zapamatování přiřazení se rozbalují u řádku. Povolení duplicity a obnova slovníku
jsou v **Dalších možnostech**. Chyby a nejistoty cen zůstávají viditelné.

Příjem cen je oddělený od přijatých účetních dokladů i ABRA. Nevytváří pohyb
skladu, účetní doklad ani evidenci celé útraty.

### Načtení vybraných cen z PDF nebo fotky

1. Vyberte nebo přetáhněte až 20 souborů PDF, JPEG nebo PNG najednou, každý do
   10 MB. Jeden soubor vytvoří jeden doklad. Vícestránkové PDF musí patřit
   k jednomu nákupu; společný sken více dokladů předem rozdělte. JPEG/PNG se
   ukládají v původní kvalitě; fotografie z telefonu
   lze hromadně vybrat přes samostatný výběr fotek. U HEIC/HEIF se prohlížeč pokusí
   o převod bez zmenšení; uložený pracovní JPEG má v názvu `-prevedeno`.
   Pokud prohlížeč formát neumí přečíst, použijte JPEG/PDF. Úplná podpora HEIC
   bez dalšího dekodéru není zaručená.
2. **Nahrát a připravit ke kontrole** založí pro každý soubor soukromý koncept
   v databázi a při zapnuté AI automaticky spustí čtení přes OpenAI na pozadí.
   Chyba jednoho souboru nezruší ostatní; u chyby se zobrazí název souboru.
   Bez AI zůstanou koncepty k ručnímu doplnění. **Navrhnout ceny** umožní čtení
   spustit později nebo zopakovat. Stránku lze zavřít a vrátit se později;
   výsledek i ruční změny přežijí restart. Během čtení je editor zamknutý.
   Originál je dostupný jen s admin PINem, vedle návrhu a s možností zvětšení.
   Fronta dokladů je dostupná i v historii. **Potvrdit a další** uloží pouze
   zkontrolované ceny aktuálního dokladu a otevře další, přednostně již připravený.
   **Přejít na další doklad** ponechá koncept rozpracovaný a ceny nepublikuje.
   Fronta zahrnuje všechny nearchivované nepotvrzené podklady, i z dřívějších nahrání.
3. Zkontrolujte datum nákupu, obchod, měnu CZK a relevantní řádky. Nejasné
   datum se nenahrazuje dneškem. Suroviny se hledají sdíleným našeptávačem;
   samotný napsaný text není přiřazení. Novou surovinu lze výslovně založit
   přímo u řádku, AI katalog nikdy nemění. Potravinové řádky bez shody v katalogu
   zůstávají v návrhu s prázdným přiřazením, i když je katalog zatím prázdný.
   **Založit novou surovinu** převezme název z dokladu a zachová množství i cenu;
   po založení řádek vyberte k uložení.
4. Uveďte skutečně zakoupené množství a konečnou cenu řádku včetně DPH.
   Dvě balení po 250 ml za 79,80 Kč znamenají 500 ml a cenu 159,60 Kč/l.
   Volitelné údaje o balení musí s množstvím souhlasit. Převody g→kg,
   ml→l a shodné jednotky zůstávají automatické.
   Při ks ↔ kg/g nebo ml/l ↔ kg/g otevře řádek **Převod jednotek**.
   Nabídne doložený obsah balení, pravidlo pro stejný výrobek a obchod,
   případně vysvětlený AI odhad hmotnosti kusu (kg/ks) nebo hustoty (kg/l = g/ml).
   Při rozporu balení s pravidlem uvidíte upozornění. Katalogové `package_size`
   není důkaz obsahu balení. ks ↔ objem ani řetězení odhadů nejsou podporované.
   Faktor můžete upravit; volba **Zadat skutečné množství v cílové jednotce**
   zadá jednorázovou celkovou hmotnost/objem. Rozlište zváženou/doloženou
   hodnotu a pracovní odhad a doplňte vysvětlení. Náhled ukazuje výsledné
   množství i cenu; zlomkové kusy se nezaokrouhlují na celé.
   Převod vždy výslovně schvalte tlačítkem **Potvrdit převod**, teprve poté
   vyberte cenu k uložení. Samotné zaškrtnutí řádku není schválení.
   Změna suroviny, množství, jednotky, balení, částky, převodu, nákupního názvu
   nebo obchodu schválení zruší. **Odmítnout** ponechá řádek nevybraný a upravitelný.
   Ruční převody a pravidla fungují i bez AI; změna suroviny nespouští placené čtení.
   Desetinná čísla dokladu zapisujte s tečkou, nejvýše 10 číslic a 8 desetinných
   míst; faktor a cílové množství dovolují 12 + 12 číslic. Výsledné množství
   se ukládá na 12 desetinných míst a musí zůstat kladné a menší než 10¹².
5. Vyberte jen řádky, jejichž ceny chcete uložit. Jednoznačné platné návrhy
   mohou být předvybrané; nejistoty, konflikt slovníku, neznámá surovina
   a nevyřešená společná sleva zůstávají nevybrané. Nulová doložená cena
   je přípustná, chybějící cena se na nulu nemění. Drogerii a nečitelné
   nevybrané řádky není potřeba opravovat.
6. Společnou slevu nikdy nerozdělujte jen mezi vybrané suroviny: nesly by
   i slevu ostatního zboží. Vyplňte doloženou konečnou cenu dotčených řádků,
   nebo je vynechte. Zaokrouhlení celé účtenky se do cen nerozděluje.
   Nejasnou sazbu DPH, dopravu, vratné obaly a záporné vratky neodhadujte.
7. **Uložit vybrané ceny** potvrdí celý výběr jednou transakcí. Neplatný
   vybraný řádek nic neuloží a zobrazí chybu u řádku. Celková útrata se
   nevyžaduje a nevybrané položky nevytvářejí frontu povinné práce.

Slovník rozlišuje obchod a normalizovaný nákupní název. Slouží jako nápověda;
nové zapamatování je volitelné zaškrtnutí u řádku. Při souběžné změně se
potvrzení zablokuje; **Další možnosti → Obnovit slovník** načte aktuální verze
pro další kontrolu. Změna slovníku nepřepisuje historické ceny.

**Zapamatovat převod** je další, samostatná nezaškrtnutá volba. Pravidlo se
uloží až společně s vybranou schválenou cenou. Vztahuje se na obchod,
normalizovaný nákupní název, surovinu, směr převodu a obsah balení; g/kg
resp. ml/l sdílejí dimenzi a počet balení sám neoznačuje jiný výrobek.
Příště se pravidlo znovu nabídne ke schválení, včetně původního označení odhadu.
Jednorázové celkové množství nelze zapamatovat. Pravidlo lze nahradit novým
faktorem se zapamatováním nebo při uložení ceny označit **Přestat nabízet uložené
pravidlo**. Při souběžné změně obnovte **Slovník a převody** v Dalších možnostech
a převod znovu schvalte. Rozporná pravidla stejného výrobku na jednom dokladu
zablokují celou transakci.

Originál a původní AI návrh zůstávají zachované. Historie uvádí vstupní
množství, přepočtené množství, faktor, vysvětlení a označení „množství odhadnuto“.
Stejné upozornění se přenáší do kalkulovaných cen a nových reportů; nemění
pravidlo úplnosti. Snapshot převodu obsahuje také původ/verzi pravidla a čas
schválení. Změna pravidla nepřepočítá historické ceny ani uložené reporty.
Oprava ceny přenese návrh převodu, ale vyžaduje nové schválení.

Stejné souborové bajty otevřou původní podklad místo dalšího AI čtení a vah.
Shodný obchod, datum a číslo dokladu upozorní na možnou duplicitu, kterou
lze výslovně potvrdit. Bez čísla dokladu nebo při jiné fotce nejsou duplicity
zaručeně rozpoznatelné. Dvojklik na potvrzení nevytvoří další ceny.

**Opravit výběr cen** založí novou verzi z původních cenových řádků; až její
potvrzení vyřadí původní výběr z nových přepočtů. **Stáhnout všechny ceny**
připraví výslovné stažení s prázdným výběrem, které je také potřeba potvrdit.
Původní řádky a originály zůstávají dohledatelné. Uložené reporty se nemění.
Historické celé nákupy jsou dostupné v samostatném rozbalovacím seznamu;
jejich opravy používají stejný nový výběrový tok. Původní JSON parser a soubory
v `priv/kitchen_costs` zůstávají pro kompatibilitu a testy starých dat;
JSON formulář a exportní endpointy už nejsou součástí obsluhy.

### Konfigurace a provoz AI čtení

Migrace `20261130130000` přidává `kitchen_price_imports`,
`kitchen_price_observations` a čtecí projekci `kitchen_effective_prices`;
staré tabulky ani data nemaže. Nastavte `KITCHEN_PRICE_IMPORTS_ENABLED=true`,
`OPENAI_API_KEY` a vlastní `KITCHEN_PRICES_OPENAI_MODEL` podporující obrázky,
PDF a strict structured outputs. Model nemá pevnou výchozí hodnotu.
Fronta Obanu `kitchen_prices` má souběžnost 1. Nastavení nevyžaduje
`INCOMING_DOCUMENTS_ENABLED` ani konfiguraci ABRA.

Přechodné chyby mají nejvýše tři pokusy; opakování může znamenat další
placené API volání. Odmítnutí, neplatný výstup a chyby konfigurace zanechají
viditelnou chybu a možnost ruční úpravy nebo nového čtení. Obnova kontroluje
terminální stavy jobu a přeruší osiřelý běh starší než deset minut.
Katalog nad 2000 aktivních surovin nebo 5000 potvrzených aliasů se neposílá
neúplný: čtení vyžádá zúžení katalogu. Jeden koncept má nejvýše 200 řádků.

Vypnutí AI zachovává potvrzené ceny, historii, ruční úpravy konceptů a odhady.
Originály jsou součástí databázových záloh; automatické mazání potvrzených
podkladů není zavedeno. Před návratem na starší aplikaci zastavte přepočty:
starší kód nové ceny nezná. Pilot na skutečných účtenkách a telefonech včetně
HEIC a dlouhých fotografií zůstává samostatným provozním ověřením.

### Ceny, historie a recepty

Detail suroviny obsahuje graf za posledních 12 kalendářních měsíců: nákupní
ceny po dnech a množstevně vážený průměr za daný den a 89 předchozích dní.
Více nákupů téhož dne se váží podle skutečného množství, v podrobnostech jsou
jednotlivé obchody, množství a částky. Podrobnosti otevře najetí, klepnutí nebo
šipky na klávesnici. Vysvětlení je pod informační ikonou.

Graf používá stejné účinné zdroje jako historie, včetně starých nákupů a jejich
oprav. Průměr zahrnuje potřebné nákupy i před začátkem grafu; bez nákupů v
90denním okně se čára přeruší. Starší fallback a ruční odhady nejsou označovány
jako vážený průměr. Budoucí nákupy se do grafu nezobrazují. Výpočet běží nad již
načtenou historií, bez dalších SQL dotazů a bez nové grafové knihovny.


V **Ceny a ruční odhady** vyhledejte surovinu a otevřete její nákupní
historii. Hledání lze kombinovat s filtrem kategorií; oba filtry zůstanou
zachované při otevření detailu suroviny. Přepínání filtrů neposílá další dotazy
do databáze. Historie zobrazuje obchod, balení, cenu za základní jednotku a změnu proti
předchozímu nákupu. Cena k datu jídla je vážený průměr podle množství za
90 kalendářních dní včetně dne jídla. Budoucí nákupy se nepoužívají.
Bez nákupu v tomto okně se použije poslední starší nákupní den s upozorněním;
při více nákupech v tomto dni se ceny opět váží množstvím. Bez předchozího
nákupu lze doplnit datovaný ruční odhad s poznámkou. Bez něj cena chybí.

Z detailu receptu otevře tlačítko **Nákladovost** samostatnou stránku
`/admin/recipes/:id/costs`. Ukazuje aktuální náklady na jednu dospělou porci
a dětské porce pro koeficient teplého jídla i snídaně. Rozpad surovin obsahuje
množství na porci, jednotkovou cenu, zdroj, náklad a procentní podíl na součtu;
řadí se od nejdražší suroviny a název vede do cenové historie.
Jde o současnou recepturu, ne průměr skutečně vydaných porcí.

Pod rozpadem jsou chybějící ceny s možností ihned zadat odhad včetně DPH
za základní jednotku (kg, l nebo ks). Ukládá se s platností od dneška ke
surovině pro všechny recepty, s automatickou poznámkou o zdrojovém receptu.
Nákupní cena má vždy přednost. Po uložení se součty ihned přepočítají.
Ruční odhad je označen jen jako zdroj ceny, bez upozornění. U staršího nákupu
upozornění zůstává. Nulové normy spotřeby nepotřebují smyšlenou nulovou cenu.
Chybějící cena při kladné spotřebě znamená neúplnou kalkulaci;
částka je pouze známý mezisoučet a procentní podíly se vztahují k němu.

### Nákladové reporty

V **Stravování → Náklady kuchyně** vyberte období nejvýše 366 dní a volitelně
jednu rezervaci. Rozhodují data jednotlivých jídel včetně příjezdu a odjezdu.
Výpočet zahrnuje dokončené pobyty a vynechává zrušené, smazané a pobyty bez
stravy. Používá stejné porce a spotřebu jako nákupní seznam, hlavní recepty,
doplňky a samostatné dětské koeficienty. Nákupní balení a sezonní zaokrouhlování
nemají na nákladovou spotřebu vliv.

Report zobrazuje celkový známý náklad, porce, průměr na porci, rozpad podle
rezervací a jednotlivých dat/jídel, receptů a surovin, zdrojové ceny a jejich
množství. Chybějící ceny, menu, recepty a neaktuální menu jsou viditelné
v neúplnosti a upozorněních. Z výsledku nevyvozujte skutečnou skladovou spotřebu.

**Uložit neměnný report** uchová snapshot receptur, množství, porcí,
koeficientů, cen i upozornění. Pozdější změna katalogu, rezervace či nákupu
uložený report nepřepíše. **Nový přepočet z aktuálních podkladů** umožní uložit
další verzi. První výpočet minulého období používá současné receptury;
neuloženou historickou podobu nelze zpětně odvodit. Výstupy jsou v Cozy,
bez CSV a samostatného PDF.

Testy pokrývají kontexty, import, souběh na samostatných DB spojeních,
PIN ochranu a LiveView průchod od účtenky po uložený report. Lokálně byla
ověřena kompilace a formátování. Při opravě pádu načítání slovníku prošly dva
cílené lokální regresní testy (prázdný formulář a filtr archivovaných vazeb).
Při optimalizaci přehledu cen prošlo šest dalších cílených testů cenových
pravidel, konstantního počtu SQL dotazů, kategorií a otevírání historie.
Celá testovací sada lokálně neběžela; výsledky CI ověří uživatel. Ověření
skutečných účtenek a jednoho víkendového menu zatím zbývá.


## Mrazák

V navigaci kuchyně otevřete **Mrazák** (`/admin/freezer`, chráněno admin PINem).
Přidejte název, množství, jednotku kg/g/l/ml/ks/porce a datum zamrazení
(výchozí datum aplikace je UTC). Umístění a poznámka jsou volitelné.
Každá krabička či várka zůstává samostatnou položkou; nejstarší jsou první.
Přehled umožňuje hledání podle názvu a přepnutí na vyřazené položky.

V poli **Propojení** vyhledejte surovinu nebo hotové jídlo (recept); hledání
ignoruje diakritiku a nabídka rozlišuje oba typy položek. Tlačítko **Bez propojení**
vazbu odstraní. Výběr předvyplní název,
který můžete upravit. Surovina vyžaduje slučitelnou jednotku (g/kg, ml/l nebo
ks); u receptu lze použít i porce. Mezi hmotností, objemem a porcemi se nic
neodhaduje. Archivované vazby zůstávají označené a dohledatelné, nové vazby
se vybírají z aktivního katalogu. Surovině použité v evidenci nelze změnit
základní jednotku.

**Odebrat** umožní část ve stejné jednotce nebo **Vše**; nulový zůstatek
položku vyřadí. **Upravit** opraví údaje a **Vyřadit** zásobu archivuje bez
smazání. Při souběžné změně se přehled obnoví a je potřeba položku znovu
otevřít. V ostatních otevřených oknech načtěte stránku znovu; v nákupu lze
použít jeho obnovení dat.

U platného menu pobytu a u skupin v plánovači se rozbalí **V mrazáku** s
počtem relevantních zásob, názvy, množstvím, datem, stářím a umístěním.
Shody vycházejí výhradně z ID hlavního receptu, doplňků a jejich surovin;
podobný název nestačí. Zásoba se v jednom bloku zobrazuje jednou.
Pro minulá jídla, neaktuální menu a zrušené pobyty se konkrétní shody nenabízejí.
Odkaz v navigaci zůstává dostupný. Nepropojené zásoby jsou u menu a nákupu
samostatně jako nejvýše pět nejstarších **Dalších zásob k využití**.

Nákup ukazuje zásoby u surovin a samostatně hotová jídla pro recepty v období
či vybraném pobytu. Jde vždy o **aktuální fyzický stav**, nikoli historickou
rekonstrukci. Datum zamrazení se nefiltruje podle období pobytu. Stáří neurčuje
trvanlivost a žádná zásoba se nerezervuje pro konkrétní skupinu.

Informace jsou pouze na obrazovce, mimo tisk nákupu. **Nákupní množství,
spotřeba, balení, zdroje, náklady ani lokální odškrtnutí se nemění.** Odebrání
je vždy ruční; otevření menu, uplynutí data jídla ani odškrtnutí nákupu nic
neodepisuje. První naplnění je ruční inventura. Nasazení vyžaduje migraci
`20261028120000_create_kitchen_freezer_items`, žádnou novou konfiguraci.

### Nasazení převodů jednotek

Migrace `20261201140000_add_ingredient_unit_conversions` přidává nullable JSONB
snapshot k cenovým pozorováním, pravidla převodů a sloupec do cenového view.
Staré zdroje mají snapshot NULL, částky ani množství se zpětně nemění.
AI používá schéma v2/prompt v3; starší návrhy v1 a běhy zůstávají čitelné,
souhlas se z nich nepřebírá. Nové služby ani secrets nejsou potřeba.
Před návratem ke staré aplikaci zastavte nové převody; stará opravná cesta jejich
snapshot nepřenáší. Down migrace odstraňuje pravidla i snapshoty, proto ji
s převodovými daty provádějte pouze po záloze.

## Pracovní režim receptů

Strukturované postupy, vaření podání, obnovení session, časovače a volitelné AI návrhy popisuje [Recepty a režim vaření](COOKING.md). Nákupní normy a ruční odepisování mrazáku zůstávají samostatné.
