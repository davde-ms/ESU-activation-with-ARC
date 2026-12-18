# SetSQLServerPAYGLicense.ps1

> [!WARNING]
> `PAYG` est une **décision de facturation Azure pour la licence du logiciel SQL Server**. Il démarre des frais Azure horaires et s'applique à **toutes les instances SQL Server de l'hôte**, pas seulement à SQL Server 2014 ou 2016. Seul le propriétaire des licences doit le choisir. Faire passer un hôte `Paid` en `PAYG` revient à ne plus s'appuyer sur sa Software Assurance ou son abonnement SQL Server; pour un hôte `LicenseOnly`, cela démarre des frais logiciels qui n'existaient pas auparavant. Ce script ne peut vérifier ni vos droits ni vos contrats.

## Objectif et périmètre

`SetSQLServerPAYGLicense.ps1` fait passer `LicenseType` à `PAYG` sur l'extension `WindowsAgent.SqlServer` existante de machines Windows activées par Arc, un hôte ou un lot CSV à la fois. C'est le seul script de ce dépôt qui modifie un `LicenseType` existant, et il n'écrit jamais d'autre valeur que `PAYG`.

Chaque cible comporte un `CurrentLicenseType` : la valeur (`Empty`, `Paid` ou `LicenseOnly`) que le propriétaire des licences a examinée pour cet hôte. Le script modifie un hôte uniquement tant que sa valeur actuelle correspond toujours à celle-ci. Il est conçu pour :

- **Ne modifier que ce qui a été examiné.** Un hôte dont la valeur actuelle diffère de `CurrentLicenseType` échoue à la validation préalable. Un hôte qui utilise déjà `PAYG` est signalé comme `AlreadyCompliant`, ce qui permet de réexécuter un fichier partiellement traité.
- **Ne jamais activer ni annuler les ESU.** Il ne modifie pas `enableExtendedSecurityUpdates`. `PAYG` maintient l'éligibilité d'un hôte inscrit; utilisez [SetSQLServerESUSubscription.ps1](SetSQLServerESUSubscription.md) séparément pour gérer les ESU.
- **Ne jamais modifier les licences par cœurs physiques.** Il ne modifie ni `UsePhysicalCoreLicense` ni aucune ressource de licence SQL Server. Les hôtes qui utilisent une licence par cœurs physiques sont refusés, sauf si vous confirmez que la licence est déjà facturée en `PAYG`; consultez [Licences par cœurs physiques](#physical-core-licenses-unlimited-virtualization).
- **Préserver tous les autres paramètres publics de l'extension**, les étiquettes et les propriétés de l'extension au moyen d'un GET-fusion-PUT vérifié. Les paramètres protégés ne sont jamais copiés.

Il n'installe pas l'extension (consultez [InstallSQLServerArcExtension.ps1](InstallSQLServerArcExtension.md)), ne fait passer aucun hôte de `PAYG` à une autre valeur, ne gère ni les machines virtuelles Azure natives ni Linux, ne modifie pas les étiquettes Azure et ne gère pas les ressources Azure SQL. Il prend en charge uniquement les points de terminaison Azure globaux. Pour choisir `Paid` ou `LicenseOnly` pour une valeur vide, utilisez [SetSQLServerLicenseType.ps1](SetSQLServerLicenseType.md).

## Quand l'utiliser

Microsoft documente les raisons courantes suivantes de faire passer SQL Server activé par Arc au paiement à l'utilisation :

- **La Software Assurance ou un abonnement SQL Server prend fin.** Microsoft indique que si vos instances SQL Server sont couvertes par une licence avec Software Assurance ou par une licence d'abonnement, vous souhaitez généralement passer à un abonnement Azure avec paiement à l'utilisation immédiatement après l'expiration. Le type de licence ne suit pas le contrat : Microsoft précise que la modification d'un contrat de licence ne change pas le type de licence configuré pour vos ressources SQL.
- **Des licences SPLA passent à la facturation Azure.** Pour cette transition, Microsoft exige des abonnements Azure gérés par un CSP et un consentement au paiement à l'utilisation récurrent. Consultez [Consentement PAYG récurrent](#recurring-payg-consent-csp-only).
- **L'avantage de double utilisation de 180 jours pendant une migration vers Azure.** La première étape indiquée par Microsoft consiste à activer le paiement à l'utilisation sur l'instance SQL Server source une fois qu'elle est activée par Arc.
- **Un `LicenseType` vide pour lequel le propriétaire des licences a choisi `PAYG`.**

Microsoft publie aussi [manage-payg-transition.ps1](https://github.com/microsoft/sql-server-samples/blob/master/samples/manage/manage-payg-transition/manage-payg-transition.ps1) et des exemples Azure Policy qui font basculer des abonnements, des groupes de ressources ou des locataires entiers. Ce script, au contraire, modifie uniquement les hôtes répertoriés dans votre CSV examiné.

## Incidence selon la valeur actuelle

| Valeur actuelle | Situation typique | Incidence de `PAYG` |
| --- | --- | --- |
| `Paid` | Licences Standard ou Enterprise par cœur avec Software Assurance, ou abonnement SQL Server, qui arrivent à échéance. | Le logiciel SQL Server est facturé à l'heure par Azure, même tant que ces licences restent actives. Effectuez le changement lorsque la couverture prend fin. |
| `LicenseOnly` | Licence perpétuelle sans Software Assurance, Server+CAL, SPLA ou éditions gratuites. | **Nouveaux frais logiciels horaires** facturés par Azure. L'hôte devient éligible aux ESU activées par Arc. |
| Vide | L'intégration a laissé la valeur non définie (`Configuration needed`). | Des frais logiciels horaires commencent; l'hôte devient éligible aux ESU activées par Arc. |

Pour chaque valeur :

- La facturation est fondée sur les cœurs auxquels l'environnement de système d'exploitation (OSE) a accès, avec le minimum de quatre cœurs documenté par Microsoft, en plus des éventuels frais ESU. Une connectivité intermittente n'arrête pas la facturation `PAYG`.
- Si l'édition Enterprise est signalée, le script avertit que, selon Microsoft, l'extension surveille l'utilisation du logiciel en tant qu'Enterprise Core.
- Si seules des éditions gratuites Developer, Evaluation ou Express sont signalées, le script avertit que Microsoft documente `LicenseOnly` pour les éditions gratuites.
- Les serveurs connectés à Azure Arc doivent se signaler auprès d'Azure au moins une fois tous les 30 jours; Microsoft indique que cette obligation est appliquée à partir de juin 2026.
- L'arrêt de `PAYG` exige une modification distincte de `LicenseType`, que ce script n'effectuera pas.

<a id="physical-core-licenses-unlimited-virtualization"></a>

### Licences par cœurs physiques (virtualisation illimitée)

Pour une machine virtuelle sous licence au moyen d'une ressource `SQLServerLicense` par cœurs physiques, `UsePhysicalCoreLicense` est appliqué dans son extension, et Microsoft exige que son `LicenseType` corresponde au `billingPlan` de la licence. Microsoft indique qu'il faut faire passer le plan de facturation de la licence SQL Server de `Paid` à `PAYG` avant de faire passer en `PAYG` les machines virtuelles individuelles comprises dans l'étendue de la licence, afin de garantir que les machines virtuelles ne sont pas facturées individuellement.

Le script ne peut pas lire ces ressources de licence sans autorisations plus étendues; il s'appuie donc sur votre confirmation :

1. Dans le portail Azure, sélectionnez **Azure Arc**, puis **SQL Server licenses** sous **Data Services**, et faites passer chaque licence couvrant les machines virtuelles au plan de facturation `PAYG`.
2. Définissez `ConfirmPhysicalCoreLicensePayg` pour ces machines virtuelles. Sans cette confirmation, une machine virtuelle avec `UsePhysicalCoreLicense` appliqué échoue à la validation préalable et rien n'est modifié dans le lot.

Microsoft indique que `PAYG` sur une telle machine virtuelle n'entraîne pas de frais supplémentaires au niveau de la machine virtuelle, mais garantit la continuité des licences et de la facturation si la licence par cœurs physiques est désactivée ou supprimée. L'avantage de virtualisation illimitée n'est pas disponible sur l'infrastructure des [fournisseurs listés](https://aka.ms/listedproviders); dans ce cas, Microsoft facture les cœurs virtuels de la machine virtuelle.

<a id="recurring-payg-consent-csp-only"></a>

### Consentement PAYG récurrent (CSP uniquement)

`ConsentToRecurringPAYG` écrit `ConsentToRecurringPAYG` avec `Consented=true` et l'heure UTC actuelle dans `ConsentTimestamp`, au format documenté par Microsoft dans [Consentement à la facturation récurrente](https://learn.microsoft.com/sql/sql-server/azure-arc/manage-pay-as-you-go-transition?view=sql-server-ver17#recurring-billing-consent). Utilisez-le uniquement pour les abonnements gérés par un CSP :

- Les nouveaux abonnements à l'utilisation ne sont pas autorisés sans ce consentement.
- Une fois enregistrée, la propriété de consentement ne peut pas être modifiée sans réinstaller l'extension.
- Après l'heure du consentement, une déconnexion de plus de 30 jours active la facturation `PAYG` récurrente, y compris 30 jours de frais rétroactifs.

Un consentement existant n'est jamais réécrit. Un hôte qui utilise déjà `PAYG` n'est pas modifié; le script n'y enregistre donc aucun consentement. Sans le commutateur, le script avertit que les abonnements gérés par un CSP l'exigent.

## Ordre requis

1. Créez le CSV avec [SetSQLServerPAYGLicense.kql](../../../samples/SetSQLServerPAYGLicense.kql), ou vérifiez des hôtes individuels avec [CheckSQLServerESUStatus.ps1](CheckSQLServerESUStatus.md).
2. Le propriétaire des licences examine chaque hôte et sa valeur actuelle à l'aide du tableau ci-dessus, et supprime toute ligne qui ne doit pas passer en `PAYG`.
3. Pour les machines virtuelles qui utilisent une licence par cœurs physiques, faites d'abord passer le plan de facturation de la licence à `PAYG`, puis confirmez.
4. Exécutez ce script avec `-DryRun` et examinez chaque avertissement.
5. Exécutez-le réellement. Il définit `PAYG` et vérifie que rien d'autre n'a changé.
6. Réexécutez la requête : les hôtes modifiés ne sont plus renvoyés. Suivez les frais dans Microsoft Cost Management.

## Protections

- Toute la validation des paramètres et du CSV a lieu avant l'authentification. Toute ligne non valide rejette le fichier entier.
- `AcceptPaygBilling` est obligatoire pour chaque hôte. `CurrentLicenseType` est obligatoire pour chaque hôte et doit valoir `Empty`, `Paid` ou `LicenseOnly`.
- La validation préalable en lecture seule se termine pour toutes les cibles avant tout PUT. Elle vérifie les fournisseurs inscrits, une machine Arc Windows connectée en mode de configuration `full` qui n'est pas une machine virtuelle Azure, l'identité exacte de l'extension, l'état de provisionnement `Succeeded`, des paramètres lisibles, la valeur examinée, le paramètre de licence par cœurs physiques et l'inventaire SQL. Si la validation préalable échoue pour une cible, quelle qu'elle soit, aucune modification n'est lancée.
- La requête est refusée si un paramètre autre que `LicenseType` (et le consentement demandé) devait changer. Après le PUT, le script vérifie le résultat.
- Juste avant chaque PUT, le script relit l'extension. Si l'hôte est passé en `PAYG` entre-temps, il est signalé comme `AlreadyCompliant`; si sa valeur ne correspond plus à la valeur examinée, ou si quoi que ce soit d'autre a changé depuis la validation préalable, l'hôte échoue et n'est pas modifié.
- Il n'existe pas de `-Force`, et le script n'écrit jamais d'autre valeur que `PAYG`.

## Rôle de moindre privilège

Utilisez les mêmes rôles que pour les autres scripts SQL. Attribuez [SQL Server Arc ESU Reader](../../../Custom%20Roles/SQL%20Server%20Arc%20ESU%20Reader.json) au niveau de l'abonnement et [SQL Server Arc ESU Operator](../../../Custom%20Roles/SQL%20Server%20Arc%20ESU%20Operator.json) sur chaque groupe de ressources de machines cibles. Aucune autorisation sur les ressources de licence SQL Server n'est nécessaire.

## Authentification

Utilisez exactement une méthode : `-userToken` avec un objet `Get-AzAccessToken` non expiré, ou l'ensemble complet `-tenantId`, `-appID`, `-clientSecret` d'un principal de service. Conservez les secrets hors des fichiers CSV et des journaux.

## Paramètres

| Paramètre | Obligatoire | Description |
| --- | --- | --- |
| `subscriptionId` | Mode unique; valeur de secours facultative en mode CSV | Abonnement contenant la machine Arc. |
| `serverResourceGroupName`, `ARCServerName` | Mode unique | Hôte cible existant. |
| `CurrentLicenseType` | Mode unique | `Empty`, `Paid` ou `LicenseOnly` : la valeur examinée pour l'hôte. L'hôte est modifié uniquement si sa valeur actuelle correspond toujours à celle-ci. |
| `AcceptPaygBilling` | Oui | Accepte la facturation Azure horaire de la licence du logiciel SQL Server de l'hôte. |
| `ConsentToRecurringPAYG` | Obligatoire pour les abonnements gérés par un CSP | Enregistre le consentement PAYG récurrent lorsqu'aucun consentement n'est enregistré. Ne l'utilisez pas pour les autres offres. Irréversible sans réinstaller l'extension. |
| `ConfirmPhysicalCoreLicensePayg` | Hôtes avec `UsePhysicalCoreLicense` appliqué | Confirme que chaque licence SQL Server couvrant l'hôte utilise le plan de facturation `PAYG`. Ignoré, avec un avertissement, sur les autres hôtes. |
| `csvFilePath` | Mode CSV | Schéma exact ci-dessous. |
| `tenantId`, `appID`, `clientSecret`; `userToken` | Selon l'authentification | Choisissez une seule méthode d'authentification. |
| `DryRun` | Non | Validation préalable complète en lecture seule et avertissements; aucun PUT. Alias `Preview`. |
| `WhatIf`, `Confirm` | Non | Contrôles `ShouldProcess` standard à impact élevé. |

Alias : `sub` (`subscriptionId`), `srg` (`serverResourceGroupName`), `server` (`ARCServerName`), `csv` (`csvFilePath`), `s`, `secret`, `sec` (`clientSecret`), `token` (`userToken`) et `Preview` (`DryRun`).

## Exemples

Prévisualiser un hôte `Paid` avec un jeton utilisateur :

```powershell
$authenticationToken = Get-AzAccessToken -ResourceUrl 'https://management.azure.com/'

./Scripts/sql/SetSQLServerPAYGLicense.ps1 `
    -subscriptionId '11111111-1111-1111-1111-111111111111' `
    -serverResourceGroupName 'rg-example-arc' `
    -ARCServerName 'sql-host-01' `
    -CurrentLicenseType Paid `
    -AcceptPaygBilling `
    -userToken $authenticationToken `
    -DryRun
```

Prévisualiser un hôte `LicenseOnly` avec un principal de service :

```powershell
./Scripts/sql/SetSQLServerPAYGLicense.ps1 `
    -subscriptionId '11111111-1111-1111-1111-111111111111' `
    -serverResourceGroupName 'rg-example-arc' `
    -ARCServerName 'sql-host-02' `
    -CurrentLicenseType LicenseOnly `
    -AcceptPaygBilling `
    -tenantId '00000000-0000-0000-0000-000000000002' `
    -appID '00000000-0000-0000-0000-000000000003' `
    -clientSecret $clientSecret `
    -DryRun
```

## Entrée CSV

Les séparateurs virgule (`,`) et point-virgule (`;`) sont détectés automatiquement à partir des en-têtes obligatoires ; aucune option de séparateur n'est nécessaire. Utilisez un seul séparateur de façon cohérente, conservez exactement les noms de colonnes ci-dessous et entourez de guillemets les champs contenant ce séparateur, des guillemets ou des sauts de ligne (doublez les guillemets internes). Les fichiers sans lignes de données, avec des en-têtes obligatoires manquants ou dont le séparateur est ambigu sont rejetés avant l'authentification. Le modèle séparé par des virgules reste valide.

Commencez avec [SetSQLServerPAYGLicense.csv](../../../samples/SetSQLServerPAYGLicense.csv). Pour créer le fichier à partir de l'inventaire Azure, définissez les valeurs au début de [SetSQLServerPAYGLicense.kql](../../../samples/SetSQLServerPAYGLicense.kql), exécutez la requête dans Azure Resource Graph Explorer et téléchargez le résultat au format CSV :

- `IncludeEmpty`, `IncludePaid` et `IncludeLicenseOnly` sélectionnent les valeurs actuelles à renvoyer. Les hôtes qui utilisent déjà `PAYG` ne sont jamais renvoyés, et `CurrentLicenseType` est renseigné à partir de la valeur actuelle.
- Aucune ligne n'est renvoyée tant que `AcceptPaygBilling` ne vaut pas `TRUE`.
- `ConsentToRecurringPAYG` est écrit sur chaque ligne; définissez-le à `TRUE` uniquement pour les abonnements gérés par un CSP.
- Les hôtes qui utilisent une licence par cœurs physiques sont exclus tant que `ConfirmPhysicalCoreLicensePayg` vaut `FALSE`. Lorsque vous le définissez à `TRUE`, il est écrit uniquement sur les lignes de ces hôtes; supprimez toute ligne dont vous n'avez pas fait passer la licence en `PAYG`.

```csv
SubscriptionId,ServerResourceGroupName,ARCServerName,CurrentLicenseType,AcceptPaygBilling,ConsentToRecurringPAYG,ConfirmPhysicalCoreLicensePayg
11111111-1111-1111-1111-111111111111,rg-example-arc,sql-host-01,Paid,TRUE,FALSE,FALSE
11111111-1111-1111-1111-111111111111,rg-example-arc,sql-host-02,LicenseOnly,TRUE,FALSE,FALSE
11111111-1111-1111-1111-111111111111,rg-example-arc,sql-host-03,Empty,TRUE,FALSE,FALSE
```

```powershell
./Scripts/sql/SetSQLServerPAYGLicense.ps1 `
    -subscriptionId '11111111-1111-1111-1111-111111111111' `
    -csvFilePath '.\samples\SetSQLServerPAYGLicense.csv' `
    -userToken $authenticationToken `
    -DryRun
```

Les sept colonnes sont obligatoires. Un abonnement vide utilise la valeur de secours de la commande. `CurrentLicenseType` accepte `Empty`, `Paid` ou `LicenseOnly` (sans distinction de casse); une ligne avec `PAYG` est rejetée, car l'hôte n'a besoin d'aucune modification. `AcceptPaygBilling` doit valoir `TRUE` sur chaque ligne. `ConsentToRecurringPAYG` et `ConfirmPhysicalCoreLicensePayg` acceptent uniquement `TRUE`, `FALSE` (sans distinction de casse) ou une valeur vide. Les hôtes en double sont rejetés. Les colonnes inconnues qui ressemblent à un champ de licence ou de facturation, comme `LicenseType`, sont rejetées; les autres colonnes inconnues sont signalées puis ignorées.

## Prévisualisation et sécurité d'exécution

`-DryRun` effectue la validation préalable, affiche chaque avertissement (portée à l'échelle de l'hôte, facturation, licence précédente, édition, consentement, état des ESU et licence par cœurs physiques) avec les instances, le type d'hôte et les cœurs détectés, et n'envoie aucun PUT. `-WhatIf` prévisualise au moyen de `ShouldProcess`; `-Confirm` demande une confirmation pour chaque hôte. Un échec de validation préalable sur une cible place les autres lignes à `NotStarted`. Les opérations réelles réessaient les réponses transitoires, acceptent uniquement des URL d'interrogation asynchrone approuvées et vérifient les paramètres finaux.

## Sortie et codes de sortie

Chaque résultat contient `RowNumber`, `SubscriptionId`, `ResourceGroupName`, `MachineName`, `MachineResourceId`, `ReviewedLicenseType`, `PreviousLicenseType`, `RequestedLicenseType`, `EffectiveLicenseType`, `ConsentToRecurringPAYGRecorded`, `PhysicalCoreLicenseApplied`, `EsuEnabled`, `HostType`, `DetectedCores`, `InstanceNames`, `Editions`, `OperationStatus`, `VerificationSucceeded` et `Message`. `PreviousLicenseType` vaut `Empty` pour une valeur vide ou absente.

`OperationStatus` vaut `Succeeded`, `AlreadyCompliant`, `Previewed`, `Declined`, `Failed` ou `NotStarted`. Le code `0` signifie que chaque ligne a réussi, était déjà conforme ou a été prévisualisée. Le code `1` signifie que la validation ou l'authentification a échoué, ou qu'une ligne a échoué, a été refusée ou n'a pas démarré.

## Dépannage

| Symptôme | Vérification |
| --- | --- |
| « not the reviewed CurrentLicenseType » | La valeur de l'hôte a changé ou le CSV est obsolète. Examinez de nouveau l'hôte, réexécutez la requête et mettez à jour la ligne uniquement après une nouvelle décision de licence. |
| « AcceptPaygBilling must be TRUE » | Définissez-le uniquement après que le propriétaire des licences a approuvé la facturation Azure de la licence du logiciel SQL Server de chaque hôte du fichier. |
| « CurrentLicenseType PAYG needs no change » | Supprimez la ligne; l'hôte utilise déjà `PAYG`. |
| « configured to use a physical-core license » | Faites d'abord passer chaque licence SQL Server couvrant la machine virtuelle au plan de facturation `PAYG`, puis définissez `ConfirmPhysicalCoreLicensePayg`. |
| « UsePhysicalCoreLicense ... readable » | Par précaution, le script échoue sans rien modifier lorsque le paramètre a une forme inattendue. Vérifiez la configuration SQL Server de la machine virtuelle dans le portail Azure. |
| Avertissement d'abonnement CSP | Arrêtez, puis réexécutez avec `ConsentToRecurringPAYG` uniquement si l'abonnement est géré par un CSP. |
| « changed after preflight » | Un autre processus a modifié l'extension. Exécutez de nouveau le script pour examiner les avertissements actuels. |

## Références

- [Faire passer le contrat de licence SQL Server à un abonnement avec paiement à l'utilisation](https://learn.microsoft.com/sql/sql-server/azure-arc/manage-pay-as-you-go-transition?view=sql-server-ver17)
- [Automatiser à grande échelle la transition vers des licences SQL avec paiement à l'utilisation](https://learn.microsoft.com/sql/sql-server/manage-license-type-at-scale?view=sql-server-ver17)
- [Gérer les licences et la facturation de SQL Server activé par Azure Arc](https://learn.microsoft.com/sql/sql-server/azure-arc/manage-license-billing?view=sql-server-ver17)
- [Configurer SQL Server activé par Azure Arc](https://learn.microsoft.com/sql/sql-server/azure-arc/manage-configuration?view=sql-server-ver17)
- [FAQ SQL Server activé par Azure Arc](https://learn.microsoft.com/sql/sql-server/azure-arc/faq?view=sql-server-ver17)
- [Exemple Microsoft : manage-payg-transition.ps1](https://github.com/microsoft/sql-server-samples/blob/master/samples/manage/manage-payg-transition/manage-payg-transition.ps1)
- [Exemple Microsoft : modify-arc-sql-license-type.ps1](https://github.com/microsoft/sql-server-samples/tree/master/samples/manage/azure-arc-enabled-sql-server/modify-license-type)

Versions d'API utilisées par ce script : machines et extensions `Microsoft.HybridCompute` `2026-07-15`, `Microsoft.AzureArcData/sqlServerInstances` `2026-01-01` et inscription des fournisseurs `2021-04-01`.
