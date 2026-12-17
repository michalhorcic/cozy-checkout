# Plány funkcí

Tento adresář slouží pro uložené plány, ke kterým se lze vracet napříč chaty.
[Šablona](TEMPLATE.md) je výchozí kostra, nikoli schválený záměr realizace.

## Přehled plánů

- [Uložené a upravitelné nákupní seznamy](2026-12-17-ulozene-nakupni-seznamy.md)
  — **návrh**; samostatná kopie nákupu z jídelního plánu, úpravy množství,
  přidání surovin i jejich rychlé založení, poznámky, trvalé odškrtnutí
  a tisk. Toto PR připravuje plán, funkce zatím není implementovaná.

- [Recepty a vaření: pracovní postup pro kuchaře](2026-12-14-recepty-a-vareni-ux.md)
  — **implementováno ve větvi; čeká na CI a provozní pilot**; společné stavy,
  pracovní karta, reálné minutky, jednodušší editor a vědomé převzetí zkušeností.

- [Přílohy pošty: IMAP a dočasné lokální úložiště](2026-12-04-prilohy-posty-na-imap.md)
  — **implementováno ve větvi; čeká na CI a izolovaný pilot**; příjem i odesílání,
  pouze stažení, součet do 15 MB a v DB jen metadata. Odchozí práce používá
  dočasný soukromý spool, příchozí a Sent obsah zůstává na IMAPu.

- [Jednoduchý editor pošty a společný podpis](2026-12-04-editor-posty-a-spolecny-podpis.md)
  — **návrh**; formátování nových zpráv a odpovědí v poštovní schránce,
  jeden společný podpis, HTML i textová varianta a zachování historie.
  Uvítací a hromadné emaily hostům jsou mimo rozsah.

- [Produktové kartičky a společné ilustrace v POS](2026-12-02-produktove-karticky-a-ilustrace-pos.md)
  — **implementováno; čeká na CI a provozní pilot**; dynamické produkty,
  uložené ilustrace přes OpenAI, shoda kartiček s POS a tisk 100 × 140 mm.
  [Zadání pro nový chat](2026-12-02-produktove-karticky-zadani-pro-novy-chat.md).

- [Převody kusů, hmotnosti a objemu při načítání cen surovin](2026-12-01-prevody-jednotek-pri-nacitani-cen.md)
  — **implementováno; čeká na CI a provozní kontrolu**; doložené i AI odhadnuté převody,
  výslovné schvalování, volitelné zapamatování a zachování historie cen.

- [Ceny surovin z nákupů přes OpenAI](2026-11-30-ai-ceny-surovin-z-nakupu.md)
  — **implementováno ve větvi, čeká na CI a pilot**; samostatný upload PDF/fotek,
  nabídka a potvrzení pouze vybraných cen, bez kontroly celé útraty
  a bez propojení s účetním vytěžováním. Zachovaná historie, společné ceny
  a hromadné načítání při párování i kalkulacích.

- [Cozy Adventure – herní UI/UX](2026-11-12-adventure-herni-ui-ux.md)
  — **schváleno k implementaci, připraveno v pracovní větvi**; scéna chaty,
  kontextové hraní, mobilní navigace, viditelný rozvoj a konkrétní odezva.
  Má přednost před dalšími 5B/5C. [Funkce](../features/ADVENTURE.md) ·
  [roadmapa a historie dodávek](2026-11-12-adventure-todos-a-prehled-sezony.md) ·
  [původní plán](2026-11-11-cozy-adventure.md).

- [Dvoufázové vytěžování a instrukce podle dodavatele](2026-11-05-vytezovani-podle-dodavatele.md)
  — **implementováno ve větvi, čeká na CI a pilot**; identifikace dodavatele,
  obecné vytěžení a samostatný dodavatelský dotaz se snapshotem instrukcí,
  editor profilů, revize a obnova běhů.
  [Návod](../features/INCOMING_DOCUMENT_FORM.md#instrukce-podle-dodavatele-a-historie-běhů).

- [Skupinové rezervace, více plátců a jednodušší zakládání pobytů](2026-11-04-skupinove-rezervace-a-vice-platcu.md)
  — **implementováno v PR**, čeká na CI a lokální kontrolu; jedna rezervace,
  společná kapacita a stravování, samostatné faktury a platby plátců,
  pohodlnější termín, sbalené pokoje a hromadné načítání přehledů.
  [Návod](../features/BILLING.md#rezervace-a-skupiny-s-více-plátci).
- [Tvorba a úprava menu přímo z receptů](2026-11-02-menu-z-receptu.md)
  — implementováno v `main`; menu, přiřazení pobytům a nákup používají odkazy
  na recepty, změny platí i do minulosti. [Současný návod](../features/CATERING.md).
  Ruční ověření konkrétních dat a zařízení zůstává samostatným krokem.
- [Integrace fakturace ubytování s ABRA Flexi](2026-10-23-abra-ubytovani.md)
  — implementované výzvy, banka, ZDD, konečné faktury a doplatky;
  [současný postup a omezení](../integrations/ABRA_INTEGRATION.md).
  Účetní schválení mapování a ověření testovací firmy zůstávají samostatné.
- [Nákupy surovin a nákladovost kuchyně](2026-10-27-nakupy-a-nakladovost-kuchyne.md)
  — implementováno v `main` od PR #55; JSON import, přiřazení surovin,
  historie cen a nákladové reporty. [Návod](../features/CATERING.md#nákupy-a-kalkulované-náklady-surovin).
  Ověření skutečných účtenek a víkendového menu zůstává provozním krokem.
- [Jednoduchá evidence mrazáku](2026-10-28-evidence-mrazaku.md)
  — implementováno; ruční evidence a informace u menu, plánovače a nákupu.
  Nákupní množství zůstávají beze změny; bez rezervací a externích notifikací.

- [Ekonomický dashboard firmy z ABRA Flexi](2026-10-28-ekonomicky-dashboard.md)
  — implementováno; samostatný modul, účetní ukazatele, kontrola úplnosti,
  denní saldo a grafy. Účetní odsouhlasení podkladů zůstává samostatným krokem.

- [Fixní a variabilní náklady v Ekonomice firmy](2026-10-29-fixni-a-variabilni-naklady.md)
  — první verze implementována v `main` od PR #68; záložka Nákladovost,
  verzované mapování a fixní/variabilní/smíšené náklady.
  [Současný návod](../features/ECONOMICS.md#nákladovost-fixní-a-variabilní-náklady).
  Smluvní závazky a provozní jednotkové ukazatele zůstávají další etapou.

Přehled implementovaných funkcí odpovídá `main` k 3. 11. 2026; návrh skupinových
rezervací byl doplněn 4. 11. 2026. Historické návrhy a záznamy ověření
v jednotlivých plánech nejsou návodem k současné obsluze ani výsledkem nové kontroly CI.

## Jak plán uložit a znovu otevřít

1. Nejprve společně připravíme plán a vyjasníme rozsah a otevřené otázky.
2. Uložíme jej například jako `docs/plans/2026-10-23-nazev-funkce.md`.
   Datum označuje vznik; název zůstává stabilní i při pozdější aktualizaci.
3. Plán obsahuje stav, datum aktualizace, přijatá rozhodnutí, dosavadní postup
   a nejbližší další krok. Otázky bez odpovědi zůstávají viditelně otevřené.
4. V novém chatu stačí odkaz na soubor a konkrétní požadavek, například:
   „Přečti plán v docs/plans/2026-10-23-nazev-funkce.md, ověř současný stav kódu
   a pokračuj nejbližším nedokončeným krokem.“
5. Po dokončení zůstává plán na stejném místě se stavem **dokončeno** a odkazy
   na implementaci a ověření. Popis skutečně dodané funkce patří do `features`
   nebo `integrations`; původní plán zachovává důvody rozhodnutí.

Navržené stavy: **návrh → připraveno → rozpracováno → dokončeno**.
Pro odložený nebo opuštěný záměr lze použít **odloženo** nebo **zrušeno** s důvodem.
Uložený plán sám nepředstavuje pokyn k zahájení implementace.
