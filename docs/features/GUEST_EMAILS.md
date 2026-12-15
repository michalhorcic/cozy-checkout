# Emaily hostům

Rozesílání hostům je dostupné v administraci v sekci **Emaily hostům** (`/admin/emails`). Zprávy se řadí do Oban fronty; stránka po zařazení zobrazuje stav aktuální rozesílky. Každý příjemce obdrží samostatný email.

Produkce používá existující SMTP účet: `MAILBOX_SMTP_ENABLED=true` a nastavení
`MAILBOX_SMTP_*` popsané v [konfiguraci pošty](../integrations/MAILBOX_SYNC.md).
Adresa odesílatele se přebírá ze stejného SMTP účtu jako u odpovědí. Bez platného
SMTP nastavení se zprávy neodesílají; start aplikace není blokován. Resend v aplikaci
zůstává, ale produkce ho nepoužívá ani jako automatický fallback.

Každý požadavek používá společný trvalý SMTP outbox. Dvojí spuštění úlohy neodešle
zprávu dvakrát. Při nejasném výsledku se odesílání automaticky neopakuje; ověřte jej
v komunikaci rezervace a případný další pokus potvrďte ručně. Přijaté zprávy mají
samostatné ukládání kopie do Odeslané pošty přes IMAP. Chyba kopie neopakuje SMTP.

HTML těla šablon jsou verzovaná v `priv/email_templates/pre_arrival/`. Pro přidání další šablony přidejte HTML soubor vhodný pro emailové klienty a její metadata (identifikátor, popis, výchozí předmět, jazyk a sezónu) do `CozyCheckout.GuestEmails.TemplateCatalog`. Interaktivní náhled `priv/static/email_pred_prijezdem.html` slouží pouze jako zdroj obsahu a není přímo odesílán.

V administraci lze místo šablony napsat vlastní prostý text; v emailu se bezpečně převede do HTML a zároveň zůstane dostupný jako textová alternativa. Při zařazení do fronty se uloží přesný obsah zobrazený v náhledu, takže pozdější úprava souboru šablony již zařazené emaily nezmění. V development prostředí se emaily zachytávají lokálně a lze je zobrazit na `/dev/mailbox`; skutečné odesílání přes SMTP je nakonfigurované pouze v produkci.

Katalogové šablony podporují proměnné `{{guest_name}}`, `{{check_in_date}}` a `{{check_out_date}}` v těle i předmětu. Datum je ve formátu `DD.MM.RRRR`; chybějící datum odjezdu má český nebo německý fallback. V editoru lze u více vybraných rezervací přepínat, pro kterou z nich se zobrazuje náhled. Historie se ukládá pro každého příjemce zvlášť a zobrazuje se v detailu rezervace. Trvalý SMTP outbox uchovává také odeslaný obsah. Stav „Accepted by provider“ znamená přijetí poštovním serverem, nikoli potvrzené doručení adresátovi.
