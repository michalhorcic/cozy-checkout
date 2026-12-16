# Economics: ověřený čtecí kontrakt ABRA Flexi

Ověřeno 29. 10. 2026 proti instanci určené lokálním `rel/env.sh.eex`, pouze
GET. Přístupové údaje a odpovědi s osobními údaji nejsou součástí repozitáře.
Toto ověření není potvrzení úplnosti účetnictví, licence všech funkcí ani
shody testovací firmy s produkcí.

## Evidence a pole

Všechny níže uvedené evidence odpověděly HTTP 200 a JSON obálkou
`{"winstrom":{"@version":"1.0","<evidence>":[...]}}`.
`@version` je verze formátu, nikoliv verze instalace ABRY.

| Evidence | Kontrakt pro Economics |
| --- | --- |
| `ucetni-obdobi` | `kod`, `platiOdData`, `platiDoData`; období `2026` je 1. 7. 2026–30. 6. 2027, `2025` je 1. 7. 2025–30. 6. 2026 |
| `ucet` (firemní účtový rozvrh) | `kod`, `nazev`, `typUctuK`, `druhUctuK`; druhy `druhUctu.naklady` a `druhUctu.vynosy` jsou rozhodující pro výsledovku |
| `pohyb-na-uctech` | `idUcetniDenik`, `idDokl`, `modul`, `ucet`, `protiUcet`, `datUcto`, `sumTuzMd`, `sumTuzDal`, `zuctovano`, `mena` |
| `ucetni-denik` | Dostupný alternativní zdroj, ale MD/Dal v jednom řádku; pro první verzi preferujeme pohyby na účtech |
| `obratova-predvaha`, `hlavni-kniha` | `ucet`, `ucetniObdobi`, `mena`, `pocatekMd`, `pocatekDal`, `pocatekMesic`, `obratMdVyb`, `obratDalVyb`, `zustatekMd`, `zustatekDal` |
| `stav-uctu` | Dostupná měsíční pole `obratMd01`…`obratMd23` a `obratDal01`…`obratDal23`; jejich indexování v hospodářském roce zatím nepoužíváme |
| `saldo-k-datu` | `idSaldoKdatu`, `idDokl`, `modul`, `datUcto`, `datSplat`, `sumCelkem`, `sumCelkemAkt`, `juhSumDat`, `mena`, `storno` |

Evidence `ucetni-osnova` také odpověděla, ale obsahuje obecnou osnovu
s třímístnými kódy. Pro firemní analytiky z pohybů se musí použít `ucet`.

Čísla jsou desetinné řetězce. Reference účtů/měn mají tvar `code:602001`,
`code:CZK`; datum například `2026-09-30+02:00`. `zuctovano` je řetězec
`"true"`. U některých tuzemských pohybů ABRA vrací prázdnou měnu: takový údaj
musí mít viditelné upozornění, nelze jej vydávat za potvrzenou měnu dokladu.
Částky `sumTuz*` jsou tuzemské částky; cizí měny se nikdy tiše nesčítají.

### Cizoměnové doklady (oprava importu EUR/USD)

Pohyby nyní přijímají CZK, EUR a USD jako měnu původního dokladu. Účetní
částky i kontrola zůstávají v Kč z `sumTuzMd` a `sumTuzDal`. Prázdná měna
u pohybů nadále znamená upozornění, nikoli domnělou potvrzenou měnu.

Veřejná demo instance ABRA byla ověřena výhradně přes GET: předvaha bez
filtru vrací více měnových řádků pro jeden účet. S `mena=code:CZK` vrací
korunový souhrn, který zahrnuje i tuzemské částky EUR zápisů. Na veřejném
demo účtu `AAA` v prosinci 2026 měly EUR pohyby tuzemské obraty MD 5 999,96
a Dal 2 400,00; stejný výsledek vrátila CZK předvaha. Implementace proto
žádá tento filtr a kontroluje měnu každého vráceného řádku, shodu MD/Dal
i počátek + obrat = konec. Cizoměnové řádky předvahy se nepřepočítávají
ani nepřičítají ke korunovým. Při ignorovaném filtru import skončí chybou.

Metadata veřejného `/c/demo/saldo-k-datu/properties.json` označují
`sumCelkem`, `sumCelkemAkt` a `juhSumDat` jako Kč a odlišují pole `*Men`.
To samo neověřuje cizoměnové částečné úhrady a kurzové rozdíly proti
firemnímu účetnictví. Do tohoto ověření zůstávají EUR/USD položky salda
viditelné s měnou, `amount=null` a důvodem `foreign_currency_saldo`.
Import výsledovky pokračuje, ale měsíční i denní souhrny salda jsou
nedostupné. Měsíční varování a důvod u položky vysvětlují omezení; žádná
neověřená částka se tiše nezapočítá ani nevynechá z úplného součtu.

Firemní ABRA nebyla při této opravě připojena. Živé srovnání předvahy a
konkrétních EUR/USD úhrad při nasazení zůstává nutné; syntetické Req.Test
podklady ověřují normalizaci, parametry, nedostupnost souhrnů a zachování
posledního snapshotu při chybě. Nevznikají dodatečná čtení po dokladech.

## Filtry, stránkování a kontrola

- `detail=custom:<pole>`, `limit` a `start` fungují. Ověřené sondy použily
  `limit=2` a pro kontrolní součty `limit=0`. Implementace používá omezené
  stránky a strop počtu stránek; `limit=0` není produkční strategie.
- `pohyb-na-uctech/(datUcto >= 2026-09-01 and datUcto <= 2026-09-30)`
  s `postingState=posted` vrátil 702 řádků, všechny v září a `zuctovano=true`.
  `unposted` v tomtéž rozsahu vrátil prázdný seznam, neplatný stav HTTP 400.
  Prázdné nezaúčtované období neověřuje chování neprázdného případu.
- Předvaha: `ucetniObdobi=code:2026`, `koncovyMesicRok=09/2026`,
  `pocetMesicu=3`. Bez filtru účtů, středisek či daňovosti.
- Saldo: `datum=2026-09-30`, `dleUcto=true`; neomezovat dolní datum, aby
  nevypadly starší neuhrazené položky. Moduly FAV/PHL jsou pohledávky,
  FAP/ZAV závazky. Identita musí zahrnout modul a zdrojový `idDokl`.
- Zakázány přepočty, párování a všechny HTTP zápisy. Přesměrování ani
  transportní retry klient neprovádí; retry importu řídí Oban.

### Kontrolní součty

| Období | Výnosy Dal − MD | Náklady MD − Dal |
| --- | --- | --- |
| 07/2026 | 159 584,06 | 75 591,72 |
| 08/2026 | 23 085,30 | 123 629,36 |
| 09/2026 | 42 890,58 | 444 045,69 |
| Součet / předvaha červenec–září | 225 559,94 | 643 266,77 |

Měsíční pohyby souhlasí s předvahou a agregáty v plánu. Rozdíl je
−417 706,83 Kč. Nejde o schválený konečný výsledek firmy.
Předvaha pro `211001` vrací počátek MD 5 150 Kč; další dvě sledované
analytiky mají počátky nula. Konečné stavy souhlasí s plánem. Význam
počátků, dvou pokladen a bankovního zůstatku musí stále potvrdit účetní.

### Historické saldo: důležitý rozdíl

Pole `zbyvaUhradit` je dnešní zbývající úhrada: v živé odpovědi může být
nula, i když `juhSumDat` (Uhrazeno k datu) je nula a doklad k historickému
konci uhrazený nebyl. Pro historický výpočet se nesmí použít dnešní zůstatek.
`sumCelkemAkt` je podle `/saldo-k-datu/properties.json` „Aktuální hodnota
faktury [Kč]“. Ve vzorku se shodovalo se `sumCelkem`, žádný rozdílný ani
částečně uhrazený případ neověřil dobropisy a opravy. Do potvrzení těchto
případů musí být historické saldo zřetelně označené jako předběžné; rozdílné
hodnoty nelze bez vysvětlení použít jako ověřený stav.

## Veřejné zdroje

- [Účetní výstupy REST API](https://podpora.flexibee.eu/cs/articles/4971496-ucetni-vystupy-v-rest-api)
- [Pohyby a postingState](https://demo.flexibee.eu/devdoc/pohyb-na-uctech)
- [Saldo k datu](https://demo.flexibee.eu/devdoc/saldo-k-datu)

Neznámé parametry mohou být ignorovány i při HTTP 200. Klient a import proto
ověřují obálku, data, stav zaúčtování a součty; dostupnost URL nestačí.

## Identifikační údaje (ověřeno 29. 10. 2026)

V obou evidencích lze ve stejném GET vyžádat `nazFirmy`, `firma`, `popis`,
`varSym` a `cisDosle`. Pohyby navíc vracejí lidské číslo v `doklad` a popisek
protiúčtu v `protiUcet@showAs`; saldo má lidské číslo v `kod`. Vzorky běžných
pohybů, pohybů na účtu 604001 a denního salda odpověděly HTTP 200; názvy,
čísla a popisy byly neprázdné. Soukromé hodnoty vzorků se neukládají do Gitu
ani logů. `firma@showAs` slouží jen jako záložní název firmy, nikoli klíč pro
sériové načítání adresáře. Žádné další GET pro jednotlivé doklady nevznikají.

Klient stále čte pouze výslovně vyjmenovaná pole. Volné poznámky, adresy,
kontaktní údaje ani kompletní doklad se kvůli identifikaci nepřebírají.
Chybějící identifikační pole nebrání finančnímu importu; požadavky na částky,
kontrolní součty, účetní typy a datumové filtry se nemění.

## Interní identita firmy pro Nákladovost (29. 10. 2026)

Oficiální [sestavování URL](https://podpora.flexibee.eu/cs/articles/4713911-sestavovani-url)
popisuje `use-internal-id=true`: k referencím se přidává atribut `internalId`.
Klient jej nově posílá v existujících GET pro pohyby a saldo. Normalizace
přebírá kladné číselné `firma@internalId` do `identification.partner_id`;
podporuje i explicitní číselnou referenci `firma`. `code:...`, názvy, prázdné
nebo neplatné hodnoty nejsou interním ID. Příznak zkráceného popisu je
`identification.description_truncated`. Obojí zůstává mimo finanční otisk
měsíčního potvrzení. Rozvrh nákladových účtů se ukládá jako `cost_accounts`
na úrovni nového snapshotu, bez změny měsíčních finančních otisků.

Tento kontrakt je doložen dokumentací a syntetickými Req.Test podklady;
v implementačním běhu nebylo dostupné připojení Economics k firemní ABŘE.
Konkrétní tvar odpovědi odvozeného účetního výstupu proto vyžaduje živou
kontrolu po importu. Při chybějícím interním ID zůstane účetní import platný,
uživatel však může výslovně zvolit náhradní pravidlo „Firma podle názvu“.
Název se neukládá do `partner_id`; pravidlo používá samostatný `partner_name`
a přesnou shodu bez velikosti písmen a okolních mezer pouze nad podklady
bez interního ID. Neprobíhá přibližné párování ani nové požadavky na adresář
nebo jednotlivé doklady.

Identita ruční výjimky je zdroj + modul + `idDokl` + účet + účetní měsíc.
`idUcetniDenik` se používá pouze uvnitř finančního otisku složení podkladu;
není samo o sobě klíčem výjimky. Změna zápisů nebo jejich ID vyvolá kontrolu,
i když se čistý součet nezměnil. Stabilita odvozených deníkových ID přes
opravy se tím nepředpokládá.
