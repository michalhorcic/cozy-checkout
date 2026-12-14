# Vegetariánské recepty 2026

`vegetarian_2026.json` je verzovaný přepis podkladu „Cozy Checkout – import 20 vegetariánských receptů“ pro migraci `20261213120000`.

- Všech 20 receptů má 4 dospělé porce. Řádky zachovávají g/ml/ks; standardní přepočet spotřeby převádí na kg/l/ks.
- Rozmezí vývaru 600–750 ml a 500–650 ml používají dolní mez jako výchozí množství; celé rozmezí je v poznámce řádku. Volitelné alternativy surovin zůstávají v poznámkách (ricotta nebo tvrdý vegetariánský sýr, zelená nebo hnědá čočka).
- Kompletní postup, konvektomat, masové varianty, přílohy, mražení, čas a společné provozní předpoklady jsou v poznámkách receptu. Model nemá vazbu mezi variantami receptu; masové varianty nejsou další započítávané recepty. Doporučené přílohy nejsou součástí množství hlavního jídla.
- Existující přesně odpovídající suroviny se stejnou základní jednotkou se znovu používají. Barvy konzervovaných fazolí se neslučují s obecnými fazolemi, cizrna se neslučuje se suchou a vegetariánský tvrdý sýr s parmazánem. Passata v gramech má samostatnou surovinu oproti stávající passatě v litrech; hustotu nelze předpokládat. Čerstvý a mražený špenát zůstávají oddělené.
- Stabilní source_key a porovnání názvů bez diakritiky, velikosti písmen a okrajových mezer chrání před opakovaným importem. Existující či archivovaný recept se nepřepisuje. Nejednoznačná shoda suroviny nebo odlišná jednotka import zastaví; transakce migrace vrátí všechny změny.
- Rollback je úmyslně nedestruktivní: zachová importovaná data včetně uživatelských úprav a vazeb. Následné spuštění je bezpečné. Migrace nemění schéma ani původní recepty a neprovádí změny v produkci v rámci vývoje.
