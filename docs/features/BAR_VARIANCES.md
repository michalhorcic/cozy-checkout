# Barový sklad: ztráty a přebytky

Záložka **Ztráty a přebytky** na `/admin/bar-stock` respektuje společný filtr
kategorií a vlastní filtr období. Přehled zachovává všechny právě sledované
produkty, i když ve zvoleném období nemají pohyby.

- Manko: záporné inventurní rozdíly.
- Odpisy: ztráty zapsané během provozu, například rozlití a rozbití.
- Ztráty celkem: manko + odpisy.
- Přebytky: kladné inventurní rozdíly. Doplnění skladu a opravy účtu sem nepatří.
- Saldo: přebytky − ztráty. Přebytky nesnižují vykázané ztráty ani jejich procento.
- Podíl ztrát: ztráty / (čistě prodané množství + ztráty), jinak 0 %.

## Ocenění

Kč představují **potenciální tržbu včetně DPH**, nikoli nákupní náklad nebo zisk.
Nové inventurní rozdíly a odpisy ukládají kopii prodejní ceny a referenčního
množství z ceníku platného při zápisu. U kusového produktu se použije cena za kus;
u nápojů cena referenční porce přepočtená na ml. Pokud jsou ceny pouze v porcích,
bez nastavení se použije nejmenší porce. V tabulce lze nastavit jinou porci v ml,
pro kterou existuje aktuální cena. Uložené ocenění změna porce ani ceníku nepřepíše.

Staré pohyby bez uložené kopie se dopočítávají z dostupného ceníku platného
v den pohybu, včetně již neaktivních historických ceníků. Jsou označené jako
dopočtené a mohou se změnit při změně historických ceníků nebo referenční porce.
Smazané ceníky se nepoužívají. U překrývajících se platností má přednost novější
začátek platnosti, poté čas vytvoření a ID.

Pohyb zapsaný nově bez ceny zůstává neoceněný i po pozdějším doplnění ceníku.
Množství se započítá vždy. Peněžní součty a grafy obsahují jen oceněnou část,
s viditelným upozorněním na neúplnost; chybějící cena neznamená nulovou hodnotu.

## Grafy a detail

Vývoj rozdílů se seskupuje po týdnech (od pondělí) nebo měsících, včetně prázdných
období. Červené ztráty jsou vlevo od nuly, modré přebytky vpravo. Žebříček zobrazuje
10 produktů s nejvyšším součtem oceněných ztrát a přebytků. Výběrem produktu
v tabulce nebo grafu se zobrazí jeho vývoj; pak lze přepnout Kč na množství
nebo otevřít historii pohybů s přesným filtrem produktu a stejným obdobím.

Období se filtruje podle UTC, konečný den včetně mikrosekund. Čas pohybu označuje
okamžik zjištění rozdílu, nikoli dobu jeho vzniku. Samotná historie zobrazuje časy
v Europe/Prague jako doposud. Agregace reportu používá tři SQL dotazy nezávisle
na počtu produktů (produkty, ceníky, denní agregace pohybů).

Migrace `20261218120000_add_bar_variance_valuation` přidává volitelnou referenční
porci produktu a cenovou kopii pohybu s databázovými omezeními. Staré pohyby se
nepřepisují. Změna nevyžaduje novou konfiguraci ani nové frontendové závislosti.
