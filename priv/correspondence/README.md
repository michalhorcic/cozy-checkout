# Veřejné e-mailové domény

`free-email-domains-9754280.json` je nezměněný snapshot seznamu
[microlinkhq/free-email-domains](https://github.com/microlinkhq/free-email-domains)
(dříve Kikobeats/free-email-domains), commit
`975428090378f75be00c0643606d1c7f831d5762`, převzatý 02.12. 2026.
Obsahuje 35 283 veřejných a jednorázových domén. MIT licence a copyright jsou
přiložené ve `free-email-domains-LICENSE.md`.

SHA-256 původního JSON:
`1cb211cf51ff60420cd53e7b3e7afd38881f953db16c898d6a559a2c9b33a198`.
Migrace kontroluje tento digest a nahraje deduplikované domény do indexované
lookup tabulky. Při běhu aplikace, potvrzení ani nasazení se seznam nestahuje.

`public-email-domains-additions-v1.txt` obsahuje lokální konzervativní doplněk:
české veřejné a historické schránky, několik dalších veřejných poskytovatelů a
rezervované example.com/org/net. Upstream není úplný — například Volný a veřejné
adresy Infomaniaku v tomto snapshotu chybějí.

Primární zdroje českých a dalších doplňků:

- [Seznam: registrace na seznam.cz, email.cz, post.cz](https://o-seznam.cz/napoveda/ucet/registrace/ucet-s-novou-emailovou-schrankou/).
- [Economia: Centrum, Atlas, Volný, cbox.cz a mujmail.cz](https://freemail.help.economia.cz/articles/44668-adresy-postovnich-serveru).
- [Tiscali: nápověda pro e-mailové aliasy](https://napoveda.tiscali.cz/index.php/Alias).
- [Infomaniak: veřejné adresy ik.me, etik.com, ikmail.com](https://www.infomaniak.com/en/support/faq/2920/discover-the-different-infomaniak-mail-plans).
- [HEY: osobní adresy hey.com](https://help.hey.com/article/748-how-do-i-sign-up-for-hey).

Legacy české domény quick.cz, iol.cz, wo.cz, o2active.cz a upcmail.cz jsou navíc
konzervativně vyloučené pro párování historické korespondence; nejde o tvrzení,
že každý poskytovatel stále nabízí nové schránky. Obdobně je zahrnuto zoznam.sk.

Seznam se používá pouze k vyloučení **samotné doménové shody**. Přesná shoda celé
adresy funguje i na veřejné doméně. Vylučují se také subdomény veřejných domén;
porovnání školních/organizačních domén je naopak přesné za celým zavináčem,
bez slučování různých škol podle společné rodičovské domény. Kontrolují se adresy,
nikoli MX hosting — vlastní školní doména může běžet na Google/Microsoft/Seznamu.
Neznámá doména nepotvrzuje školu ani její vlastnictví, proto stále vyžaduje ruční
potvrzení. Interní SQL normalizace podporuje běžné ASCII a punycode DNS názvy.

Tyto verzované soubory neměnit zpětně: odkazuje na ně historická migrace
`20261202210000_add_correspondence_domain_suggestions.exs`. Pro aktualizaci
přidat nový snapshot s licencí, digestem a novou migrací (včetně aktualizace
klasifikace v tabulce). Překlasifikování nesmí měnit žádná ruční rozhodnutí.
