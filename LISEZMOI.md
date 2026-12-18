# Activation des ESU avec Azure Arc

> English instructions are available in [README.md](README.md).

<a id="table-des-matieres"></a>
## Table des matières

- [Vue d'ensemble](#vue-densemble)
- [Choisir une procédure ESU](#choisir-une-procedure-esu)
- [Avant de commencer](#avant-de-commencer)
- [ESU Windows Server](#esu-windows-server)
- [ESU SQL Server](#esu-sql-server)
- [Exemples et documentation détaillée](#exemples-et-documentation-detaillee)
- [Contribution](#contribution)
- [Licence](#licence)

<a id="vue-densemble"></a>
## Vue d'ensemble

Ce référentiel fournit deux procédures PowerShell 7 distinctes pour les mises à jour de sécurité étendues (ESU) activées par Azure Arc :

- Les ressources de licences ESU Azure Arc pour Windows Server 2012, Windows Server 2012 R2 et Windows Server 2016.
- Les abonnements ESU SQL Server par machine Arc/OSE pour SQL Server 2014 et SQL Server 2016.

Les scripts utilisent directement les API REST Azure Resource Manager. Ils prennent en charge les opérations individuelles et en bloc, les contrôles d'état en lecture seule, les modes de prévisualisation pour les modifications prises en charge, ainsi que l'authentification par jeton utilisateur ou principal de service.

Ces scripts n'intègrent pas les machines à Azure Arc et ne déploient pas les correctifs ESU. Les machines doivent déjà être connectées à Azure Arc et satisfaire aux exigences de la procédure sélectionnée.

<a id="choisir-une-procedure-esu"></a>
## Choisir une procédure ESU

Les licences ESU Windows Server et les abonnements ESU SQL Server utilisent des ressources Azure, des autorisations, des règles d'éligibilité et des modèles de facturation différents. N'utilisez pas une procédure pour gérer l'autre.

| Procédure | Produits pris en charge | Ressource Azure modifiée | Point de départ |
| --- | --- | --- | --- |
| ESU Windows Server | Windows Server 2012, 2012 R2 et 2016 | `Microsoft.HybridCompute/licenses` et profils de licence des machines | [ESU Windows Server](#esu-windows-server) |
| ESU SQL Server | SQL Server 2014 et 2016 sur des machines Windows connectées à Azure Arc | Paramètres d'hôte de `Microsoft.HybridCompute/machines/extensions/WindowsAgent.SqlServer` | [ESU SQL Server](#esu-sql-server) |

### Différences entre les ESU Windows et SQL

Les ESU Windows Server et SQL Server n'utilisent pas le même modèle d'objets Azure. Les ESU Windows Server créent une ressource de licence et l'attribuent au moyen d'un profil de licence de machine. La procédure SQL implémentée ici ne crée aucun objet de licence comparable : elle active un abonnement ESU dans l'extension `WindowsAgent.SqlServer` de chaque machine Arc.

| Caractéristique | ESU Windows Server | ESU SQL Server implémentées ici |
| --- | --- | --- |
| Objet de licence Azure | `Microsoft.HybridCompute/licenses` | Aucun |
| Emplacement de la configuration | Ressource de licence et profil de licence de machine | Paramètres de l'extension `WindowsAgent.SqlServer` |
| Opération | Créer une licence, puis l'attribuer | Activer ou annuler un abonnement par machine Arc/OSE |
| Saisie des cœurs | Le client fournit les cœurs à licencier | Azure détecte les cœurs visibles par l'environnement du système d'exploitation (OSE) |
| SQL Server dans une machine virtuelle | Sans objet | Azure mesure les vCœurs visibles par cette machine virtuelle, avec le minimum documenté de quatre cœurs |
| SQL Server directement sur un serveur physique | Sans objet | Azure mesure les cœurs physiques visibles par cet OSE, avec le minimum documenté de quatre cœurs |
| Groupe de ressources de licence distinct | Pris en charge pour les ressources de licence Windows | Sans objet, car aucune ressource de licence SQL n'est créée |

Dans cette documentation, **par machine Arc/OSE** désigne la machine virtuelle invitée lorsque SQL Server s'exécute dans une machine virtuelle, et non l'hyperviseur physique. Le client active séparément l'abonnement ESU SQL sur chaque machine virtuelle SQL connectée à Arc qu'il souhaite couvrir; Azure mesure les vCœurs de cette machine virtuelle plutôt que tous les cœurs de l'hôte de virtualisation.

**Important :** les valeurs d'extension `Paid`, `PAYG` et `LicenseOnly` décrivent le mode de licence du logiciel SQL Server sous-jacent; elles ne représentent pas l'état de paiement des ESU. `Paid` désigne une licence apportée par le client avec Software Assurance active ou un abonnement SQL Server, `PAYG` signifie que la licence du logiciel SQL est facturée par Azure et `LicenseOnly` désigne une licence sans l'avantage d'abonnement requis. Seuls `Paid` et `PAYG` sont éligibles à l'abonnement ESU activé par Arc. Le paramètre distinct `enableExtendedSecurityUpdates` contrôle l'inscription et la mesure ESU. `SetSQLServerESUSubscription.ps1` ne définit ni ne modifie jamais `LicenseType` : l'hôte doit déjà être `Paid` ou `PAYG`, et les hôtes `LicenseOnly` ou sans valeur sont bloqués au lieu d'être convertis. `InstallSQLServerArcExtension.ps1` définit `LicenseType` uniquement lorsqu'il installe une extension absente, et seulement à `Paid` ou `LicenseOnly`. `SetSQLServerLicenseType.ps1` renseigne uniquement un `LicenseType` vide, n'écrase jamais une valeur existante et exige une confirmation explicite pour la valeur choisie. `SetSQLServerPAYGLicense.ps1` est le seul script qui modifie une valeur existante, et uniquement en `PAYG` : il fait passer un hôte en `PAYG` lorsque sa valeur actuelle correspond toujours à la valeur examinée (`Empty`, `Paid` ou `LicenseOnly`), après une acceptation explicite de la facturation. Consultez l'[explication détaillée de LicenseType](docs/Français/sql/README.md#sql-license-type), [comment LicenseType est renseigné](docs/Français/sql/README.md#how-licensetype-gets-populated) et [pourquoi le script ESU ne modifie jamais LicenseType](docs/Français/sql/SetSQLServerESUSubscription.md#why-licensetype-is-never-changed).

SQL Server propose également un modèle distinct de virtualisation illimitée par cœurs physiques qui crée une ressource `Microsoft.AzureArcData/sqlServerEsuLicenses`. Cette ressource peut couvrir les machines virtuelles Arc éligibles au niveau d'un groupe de ressources, d'un abonnement ou d'un locataire. Ce dépôt ne crée, ne gère et n'applique pas ces licences mutualisées par cœurs physiques.

<a id="avant-de-commencer"></a>
## Avant de commencer

### Prérequis communs

- Un locataire Microsoft Entra et un abonnement Azure actif.
- PowerShell 7.x ou une version ultérieure. Consultez [Installer PowerShell sur Windows](https://learn.microsoft.com/fr-fr/powershell/scripting/install/install-powershell-on-windows).
- Des machines cibles déjà connectées à Azure Arc. Consultez les [prérequis de l'agent Connected Machine](https://learn.microsoft.com/fr-fr/azure/azure-arc/servers/prerequisites).
- Les autorisations Azure requises pour la procédure sélectionnée et pour chaque abonnement et groupe de ressources concerné.
- Un inventaire client, une éligibilité de licence et des informations de facturation vérifiés avant toute modification.

Les scripts n'exigent pas le module Az PowerShell lorsque l'authentification par principal de service est utilisée. L'authentification par jeton utilisateur exige un objet de jeton tel que celui renvoyé par `Get-AzAccessToken`.

### Format des fichiers CSV en entrée

Tous les scripts acceptant un fichier CSV en entrée prennent en charge les virgules (`,`) ou les points-virgules (`;`), détectés automatiquement à partir des en-têtes obligatoires du script. Aucun paramètre de séparateur ni fichier auxiliaire partagé n'est nécessaire : les scripts restent autonomes.

Utilisez un seul séparateur dans tout le fichier. Placez entre guillemets les champs contenant ce séparateur, des guillemets ou des sauts de ligne, selon les règles CSV habituelles. Les noms de colonnes, les valeurs obligatoires et la validation des licences restent inchangés; consultez le modèle CSV et le guide du script choisi. Les exports CSV restent séparés par des virgules.

Si aucun séparateur ne produit tous les en-têtes obligatoires, l'erreur indique les colonnes manquantes de la correspondance la plus proche. Les fichiers dont les deux interprétations contiennent tous les en-têtes obligatoires sont rejetés comme ambigus. Les fichiers vides ou ne contenant que les en-têtes sont rejetés. Les lignes préliminaires Excel `sep=` ne sont pas prises en charge : commencez le fichier par les véritables en-têtes de colonnes.

<a id="prise-en-charge-des-environnements-azure"></a>
### Prise en charge des environnements Azure

Les scripts actuels ciblent Azure global. Ils utilisent le point de terminaison Azure Resource Manager global (`management.azure.com`) et le point de terminaison Microsoft Entra global (`login.microsoftonline.com`), et ils valident les URL des réponses ARM par rapport à l'hôte Azure global. Ils ne sont pas compatibles avec Azure Government dans leur état actuel.

Azure Government utilise des points de terminaison de gestion et d'authentification différents, et la disponibilité des fonctionnalités peut varier selon le cloud et la région. Microsoft documente actuellement SQL Server activé par Azure Arc dans la région US Government Virginia sous Windows avec un ensemble limité de fonctionnalités. Consultez [SQL Server activé par Azure Arc dans Azure Government](https://learn.microsoft.com/fr-fr/sql/sql-server/azure-arc/us-government-region?view=sql-server-ver17) pour connaître la disponibilité et les limitations actuelles.

La prise en charge d'Azure Government nécessiterait une configuration tenant compte du cloud pour les points de terminaison et l'audience des jetons, la validation des hôtes approuvés pour les réponses ARM Government, les points de terminaison régionaux propres à Government, ainsi qu'une validation distincte des API, fournisseurs, rôles et tests de régression. N'adaptez pas ces scripts en remplaçant simplement les URL sans effectuer cette validation.

### Options d'authentification

Utilisez l'une des méthodes d'authentification suivantes :

1. Transmettez un objet de jeton utilisateur avec `-userToken` :

   ```powershell
   $authenticationToken = Get-AzAccessToken -ResourceUrl https://management.azure.com/
   ```

2. Transmettez `-tenantId`, `-appID` et `-clientSecret` pour un principal de service Microsoft Entra.

L'identité authentifiée doit disposer des attributions de rôles requises dans tous les abonnements concernés. Ne placez jamais de véritables informations d'identification dans les fichiers CSV, l'historique des commandes, la documentation ou les journaux.

### Sécurité, licences et facturation

L'édition ESU, le type et le nombre de cœurs, la cible, l'état d'activation, l'année du programme, l'ID de facture et la gestion des exceptions peuvent avoir une incidence sur la facturation et la conformité. Vérifiez les conditions de licence Microsoft applicables avant d'utiliser ces scripts. Des choix incorrects peuvent entraîner des frais excessifs ou une non-conformité.

- Commencez par les scripts d'état en lecture seule.
- Utilisez `-DryRun` ou `-WhatIf` lorsque le script sélectionné le prend en charge, puis examinez le plan complet avant toute modification.
- Remplacez chaque valeur fictive des exemples par des données client vérifiées.
- Confirmez le résultat avec le script d'état en lecture seule correspondant.
- Ne supposez pas que l'activation de l'accès ESU installe les correctifs.

Les licences ESU Windows Server activées sont facturées selon les cœurs provisionnés, même lorsqu'elles ne sont pas attribuées. Une inscription tardive et certaines modifications de licence peuvent entraîner une rétrofacturation. La réduction du nombre de cœurs, la désactivation ou la suppression d'une licence peuvent rester facturables pendant un maximum de cinq jours. Confirmez les conditions actuelles dans les [informations officielles sur la facturation ESU Windows Server](https://learn.microsoft.com/fr-fr/azure/azure-arc/servers/billing-extended-security-updates).

Les informations et scripts de ce référentiel sont fournis tels quels et ne remplacent pas des conseils professionnels, juridiques ou relatifs aux licences.

<a id="esu-windows-server"></a>
## ESU Windows Server

### Périmètre et exigences

La création de licences accepte les valeurs `Target` exactes suivantes :

- `Windows Server 2012`
- `Windows Server 2012 R2`
- `Windows Server 2016`

Utilisez l'agent Connected Machine 1.34 ou ultérieur pour Windows Server 2012/R2 et 1.62 ou ultérieur pour Windows Server 2016. Consultez les [instructions actuelles de préparation des ESU Windows Server](https://learn.microsoft.com/fr-fr/azure/azure-arc/servers/prepare-extended-security-updates) avant l'inscription.

Les ESU Windows Server 2016 activées par Azure Arc prennent en charge les éditions Standard et Datacenter. Le programme SPLA et les mécanismes `InvoiceId`, `ProgramYear`, Visual Studio dev/test et d'étiquettes d'exception de Windows Server 2012/R2 ne sont pas pris en charge pour Windows Server 2016. La fin du support de Windows Server 2016 est fixée au 12 janvier 2027 et la facturation ESU commence le 13 janvier 2027.

Les serveurs avec Azure Arc utilisés pour ces ESU ne sont actuellement pas pris en charge dans Azure géré par 21Vianet. Installez le package de licence et la mise à jour de la pile de maintenance applicables au système d'exploitation cible; ne réutilisez pas un package Windows Server 2012 comme prérequis Windows Server 2016.

### Autorisations requises

Le rôle personnalisé [ARC ESU License Administrator](Custom%20Roles/ARC%20ESU%20License%20Administrator.json) contient les actions requises sur les licences et les profils de licence des machines :

- `Microsoft.HybridCompute/licenses/read`
- `Microsoft.HybridCompute/licenses/write`
- `Microsoft.HybridCompute/licenses/delete`
- `Microsoft.HybridCompute/machines/licenseProfiles/read`
- `Microsoft.HybridCompute/machines/licenseProfiles/write`
- `Microsoft.ResourceGraph/resources/read` (utilisée par `BulkDeleteESULicenses.ps1` pour trouver les serveurs attribués à chaque licence; les résultats se limitent aux ressources que l'identité peut lire)

Attribuez le rôle à chaque étendue contenant des licences ESU Windows Server ou des machines Azure Arc cibles. Les attributions inter-abonnements exigent un accès aux abonnements des machines et des licences.

### Procédure recommandée

1. Exécutez `CheckESUStatus.ps1` pour inventorier les attributions existantes sans effectuer de modification.
2. Choisissez le script de ressource unique ou en bloc correspondant à l'opération souhaitée.
3. Copiez le modèle CSV applicable et vérifiez la cible, l'édition, le type et le nombre de cœurs, la version de l'agent, les valeurs de transition et l'intention d'attribution.
4. Exécutez un mode de prévisualisation pris en charge et examinez le plan complet.
5. Exécutez la modification approuvée, puis vérifiez de nouveau l'état.

### Catalogue des scripts et guides

| Objectif | Guide | Modèle CSV ou point de départ |
| --- | --- | --- |
| Vérifier l'état des attributions sans modification | [CheckESUStatus.ps1](docs/Français/windows/CheckESUStatus.md) | [Modèle d'état](samples/CheckESUStatus.csv) |
| Créer ou mettre à jour une licence | [CreateESULicense.ps1](docs/Français/windows/CreateESULicense.md) | Vérifiez la cible, l'édition, le type et le nombre de cœurs et l'état dans le guide |
| Attribuer ou dissocier une licence existante | [AssignESULicense.ps1](docs/Français/windows/AssignESULicense.md) | Utilisez ce script lorsque les ressources du serveur et de la licence sont connues |
| Créer ou mettre à jour des licences en bloc, avec attribution facultative | [ManageESULicenses.ps1](docs/Français/windows/ManageESULicenses.md) | [Modèle de licences](samples/ManageESULicenses.csv) |
| Attribuer ou dissocier des licences existantes en bloc ou entre abonnements | [ManageESUAssignments.ps1](docs/Français/windows/ManageESUAssignments.md) | [Modèle d'attributions](samples/ManageESUAssignments.csv) |
| Supprimer une licence | [DeleteESULicense.ps1](docs/Français/windows/DeleteESULicense.md) | Consultez l'avertissement relatif à la suppression et à la facturation dans le guide |
| Dissocier et supprimer des licences en bloc, par exemple à la fin d'une période ESU | [BulkDeleteESULicenses.ps1](docs/Français/windows/BulkDeleteESULicenses.md) | [Modèle de suppression en bloc](samples/BulkDeleteESULicenses.csv) |

Exemple de commande d'inventaire en lecture seule :

```powershell
./Scripts/windows/CheckESUStatus.ps1 -subscriptionId "00000000-0000-0000-0000-000000000001" -userToken $authenticationToken -serverResourceGroupName "rg-exemple-arc" -ARCServerName "serveur-01"
```

Exemple de prévisualisation en bloc :

```powershell
./Scripts/windows/ManageESULicenses.ps1 -subscriptionId "00000000-0000-0000-0000-000000000001" -userToken $authenticationToken -licenseResourceGroupName "rg-exemple-esu" -location "EastUS" -state "Deactivated" -edition "Standard" -csvFilePath ".\samples\ManageESULicenses.csv" -DryRun
```

### Mise hors service des licences à la fin d'une période ESU

La période ESU de Windows Server 2012 et Windows Server 2012 R2 a pris fin le 13 octobre 2026. À minuit UTC le 14 octobre 2026, Azure Arc a désactivé ces licences ESU. Les licences désactivées restent visibles dans Azure, mais elles ne permettent plus d'inscrire d'autres serveurs ni de recevoir les mises à jour de sécurité publiées après le 13 octobre 2026. Consultez [Déployer et gérer par programmation les licences Extended Security Updates activées par Azure Arc](https://learn.microsoft.com/fr-fr/azure/azure-arc/servers/api-extended-security-updates).

Pour supprimer ces licences, utilisez [BulkDeleteESULicenses.ps1](docs/Français/windows/BulkDeleteESULicenses.md). Pour chaque licence sélectionnée, il exporte un inventaire avant modification, dissocie les serveurs attribués, confirme chaque dissociation et supprime la licence uniquement lorsque tous les serveurs découverts ont été dissociés. Par défaut, il traite uniquement les licences Windows Server 2012 et Windows Server 2012 R2; les licences Windows Server 2016 ne sont traitées que si `-target` les inclut explicitement. Avant de l'exécuter, examinez les limites décrites dans le guide : la découverte des attributions porte uniquement sur l'abonnement qui contient chaque licence, et les serveurs dont le profil de licence contient une attestation Software Assurance, un paiement à l'utilisation ou un Hotpatch actif sont ignorés. La suppression d'une licence peut rester facturée pendant un maximum de cinq jours.

Exemple de prévisualisation de la mise hors service :

```powershell
./Scripts/windows/BulkDeleteESULicenses.ps1 -licenseSubscriptionId "00000000-0000-0000-0000-000000000001" -userToken $authenticationToken -licenseResourceGroupName "rg-exemple-esu" -DryRun
```

<a id="esu-sql-server"></a>
## ESU SQL Server

> [!IMPORTANT]
> **Vérifiez le `LicenseType` de l'extension SQL avant d'essayer d'activer les ESU.** L'intégration peut le laisser vide, ce que Microsoft signale comme `Configuration needed` : le processus d'intégration n'avait pas assez d'informations pour configurer automatiquement le type de licence. Une valeur vide bloque l'inscription aux ESU, et le script ESU ne la renseigne jamais. Lisez [Comment LicenseType est renseigné](docs/Français/sql/README.md#how-licensetype-gets-populated), laissez le titulaire des licences choisir la valeur, puis utilisez [SetSQLServerLicenseType.ps1](docs/Français/sql/SetSQLServerLicenseType.md). Ce script renseigne uniquement les valeurs vides et affiche l'incidence sur les licences et la facturation avant toute modification. Pour faire passer au paiement à l'utilisation des hôtes dont la valeur est vide, `Paid` ou `LicenseOnly` après une décision de licence, utilisez plutôt [SetSQLServerPAYGLicense.ps1](docs/Français/sql/SetSQLServerPAYGLicense.md).

### Périmètre et exclusions

Cette procédure prend en charge les instances SQL Server 2014 et SQL Server 2016 sur des machines Windows déjà connectées à Azure Arc, sous réserve de la limitation décrite dans la section [Prise en charge des environnements Azure](#prise-en-charge-des-environnements-azure). Elle utilise l'extension Azure pour SQL Server et les paramètres d'abonnement ESU par machine Arc/OSE. Lisez la [présentation du modèle d'objets ESU SQL Server](docs/Français/sql/README.md) avant d'utiliser les scripts SQL, en particulier si vous connaissez la procédure d'attribution des licences Windows Server.

Elle ne permet pas de :

- Installer, mettre à niveau ou réparer l'agent Connected Machine.
- Gérer les machines virtuelles Azure natives ou les machines Linux.
- Gérer les ressources mutualisées `sqlServerEsuLicenses` par cœurs physiques ou la virtualisation illimitée.
- Déterminer l'éligibilité de licence du client.
- Déployer automatiquement les correctifs ESU.

Exécutez l'évaluation des prérequis avant d'installer l'extension ou de modifier un abonnement. Elle distingue les éléments d'éligibilité, la disponibilité de l'extension, l'actualité de l'inventaire, la prise en charge régionale et les conditions bloquantes de la machine.

### Autorisations requises

Utilisez les rôles de moindre privilège fournis aux étendues suivantes :

| Rôle | Étendue | Objectif |
| --- | --- | --- |
| [SQL Server Arc ESU Reader](Custom%20Roles/SQL%20Server%20Arc%20ESU%20Reader.json) | Abonnement | Lecture des fournisseurs, machines, extensions et inventaires SQL |
| [SQL Server Arc ESU Operator](Custom%20Roles/SQL%20Server%20Arc%20ESU%20Operator.json) | Chaque groupe de ressources contenant des machines Arc cibles | Installation de l'extension SQL et mise à jour de ses paramètres publics |

Les opérations de prérequis et d'état en lecture seule exigent uniquement le rôle Reader. L'installation de l'extension et les modifications du type de licence et de l'abonnement ESU exigent le rôle Reader sur l'abonnement et le rôle Operator sur chaque groupe de ressources contenant les ressources `Microsoft.HybridCompute/machines` cibles. Aucun groupe de ressources de licence SQL distinct n'existe dans la procédure implémentée ici.

### Procédure recommandée

1. Exécutez `TestSQLServerArcESUPrerequisites.ps1` pour évaluer la machine, l'extension, l'inventaire, la région et les éléments relatifs aux instances SQL.
2. Exécutez `InstallSQLServerArcExtension.ps1` uniquement lorsque l'extension attendue est absente et que les prérequis externes sont confirmés.
3. Exécutez `CheckSQLServerESUStatus.ps1` pour relever l'état actuel de l'hôte et des instances, y compris `LicenseType`.
4. Uniquement si `LicenseType` est vide, et après la décision du titulaire des licences, exécutez `SetSQLServerLicenseType.ps1 -DryRun`, examinez chaque avertissement, puis exécutez-le réellement. Si le titulaire des licences décide plutôt de payer le logiciel SQL Server par l'intermédiaire d'Azure, y compris sur un hôte déjà `Paid` ou `LicenseOnly`, utilisez `SetSQLServerPAYGLicense.ps1 -DryRun`, examinez chaque avertissement, puis exécutez-le réellement.
5. Exécutez `SetSQLServerESUSubscription.ps1 -DryRun` et examinez l'activation ou l'annulation proposée.
6. Exécutez la modification approuvée, puis vérifiez de nouveau l'état.

Le script de cycle de vie préserve les autres paramètres publics de l'extension au moyen d'une mise à jour GET-fusion-PUT. Sa voie `Disable` reste disponible lorsque les éléments d'inventaire sont dégradés afin de permettre l'annulation des frais futurs, tout en exigeant l'identité attendue de l'extension et des paramètres lisibles.

### Catalogue des scripts et guides

| Objectif | Guide | Modèle CSV | Rôle minimal |
| --- | --- | --- | --- |
| Comprendre les objets ESU SQL, les modèles de mesure et l'étendue des groupes de ressources | [Présentation des ESU SQL Server](docs/Français/sql/README.md) | Sans objet | Aucun |
| Évaluer les prérequis et les éléments d'éligibilité | [TestSQLServerArcESUPrerequisites.ps1](docs/Français/sql/TestSQLServerArcESUPrerequisites.md) | [Modèle d'état](samples/CheckSQLServerESUStatus.csv) | Reader |
| Installer l'extension Azure pour SQL Server lorsqu'elle est absente | [InstallSQLServerArcExtension.ps1](docs/Français/sql/InstallSQLServerArcExtension.md) | [Modèle d'installation](samples/InstallSQLServerArcExtension.csv) | Reader + Operator |
| Vérifier sans modification les ESU, l'inventaire et les éléments de mesure | [CheckSQLServerESUStatus.ps1](docs/Français/sql/CheckSQLServerESUStatus.md) | [Modèle d'état](samples/CheckSQLServerESUStatus.csv) | Reader |
| Définir un `LicenseType` vide après une décision de licence (n'écrase jamais) | [SetSQLServerLicenseType.ps1](docs/Français/sql/SetSQLServerLicenseType.md) | [Modèle de type de licence](samples/SetSQLServerLicenseType.csv) | Reader + Operator |
| Faire passer en `PAYG` des hôtes examinés dont la valeur est vide, `Paid` ou `LicenseOnly` | [SetSQLServerPAYGLicense.ps1](docs/Français/sql/SetSQLServerPAYGLicense.md) | [Modèle PAYG](samples/SetSQLServerPAYGLicense.csv) | Reader + Operator |
| Activer ou annuler un abonnement ESU par machine Arc/OSE | [SetSQLServerESUSubscription.ps1](docs/Français/sql/SetSQLServerESUSubscription.md) | [Modèle de cycle de vie](samples/SetSQLServerESUSubscription.csv) | Reader + Operator |

### Générer les fichiers CSV SQL avec Azure Resource Graph

Utilisez ces requêtes dans [Azure Resource Graph Explorer](https://portal.azure.com/#view/HubsExtension/ArgQueryBlade), puis téléchargez le résultat au format CSV. Chaque requête projette uniquement les colonnes exactes acceptées par son script :

| Objectif du CSV | Requête | Remarques |
| --- | --- | --- |
| Évaluation des prérequis et état | [CheckSQLServerESUStatus.kql](samples/CheckSQLServerESUStatus.kql) | Renvoie les machines Arc Windows connectées qui signalent la découverte de SQL Server. |
| Installation de l'extension SQL | [InstallSQLServerArcExtension.kql](samples/InstallSQLServerArcExtension.kql) | Renvoie les hôtes SQL détectés sans `WindowsAgent.SqlServer`. Définissez le type de licence et la confirmation des prérequis au début de la requête. |
| Type de licence vide | [SetSQLServerLicenseType.kql](samples/SetSQLServerLicenseType.kql) | Renvoie uniquement les hôtes dont le `LicenseType` est vide (`Configuration needed`). Définissez le type de licence et sa confirmation correspondante au début de la requête. |
| Passage en PAYG | [SetSQLServerPAYGLicense.kql](samples/SetSQLServerPAYGLicense.kql) | Renvoie les hôtes dont le `LicenseType` est l'une des valeurs sélectionnées (vide, `Paid` ou `LicenseOnly`), jamais `PAYG`, et renseigne `CurrentLicenseType` à partir de la valeur actuelle. Sélectionnez les valeurs et définissez `AcceptPaygBilling` au début de la requête. Les hôtes qui utilisent une licence par cœurs physiques sont exclus, sauf si `ConfirmPhysicalCoreLicensePayg` vaut `TRUE`. |
| Activation ou annulation des ESU | [SetSQLServerESUSubscription.kql](samples/SetSQLServerESUSubscription.kql) | Renvoie une ligne par hôte. Les lignes `Enable` ne sont renvoyées que pour les hôtes dont toutes les instances sont SQL Server 2014/2016 Standard, Enterprise ou Developer hors production confirmée, conformément aux vérifications du script. Définissez l'action et toutes les valeurs applicables de facturation, environnement et prérequis au début de la requête. `RequestedLicenseType` sert uniquement à vérifier la valeur actuelle; le script ne la modifie jamais. |

Sélectionnez tous les abonnements contenant les machines Arc cibles avant d'exécuter une requête. Les requêtes d'installation, de type de licence, de passage en PAYG et de cycle de vie ne renvoient volontairement aucune ligne de modification tant que leurs constantes obligatoires ne contiennent pas des valeurs valides et explicitement vérifiées. Exécutez le fichier CSV obtenu avec le mode `-DryRun` du script avant d'approuver une opération active. L'inventaire Resource Graph constitue uniquement un élément de découverte; il n'établit ni le droit de licence ni le respect des prérequis externes.

Exemple d'évaluation des prérequis en lecture seule :

```powershell
./Scripts/sql/TestSQLServerArcESUPrerequisites.ps1 -subscriptionId "00000000-0000-0000-0000-000000000001" -userToken $authenticationToken -serverResourceGroupName "rg-exemple-arc" -ARCServerName "serveur-sql-01"
```

Exemple de prévisualisation du cycle de vie :

```powershell
./Scripts/sql/SetSQLServerESUSubscription.ps1 -subscriptionId "00000000-0000-0000-0000-000000000001" -userToken $authenticationToken -serverResourceGroupName "rg-exemple-arc" -ARCServerName "serveur-sql-01" -Action Enable -Environment Production -AcceptBackBilling -ConfirmExternalPrerequisites -DryRun
```

<a id="exemples-et-documentation-detaillee"></a>
## Exemples et documentation détaillée

Utilisez les guides maintenus pour consulter les définitions complètes des paramètres, les schémas CSV, les règles de validation, les champs de sortie, le comportement inter-abonnements et les exemples :

| Produit | Guides en anglais | Guides en français | Scripts | Exemples |
| --- | --- | --- | --- | --- |
| ESU Windows Server | [Documentation Windows en anglais](docs/English/windows/) | [Documentation Windows en français](docs/Français/windows/) | [Scripts Windows](Scripts/windows/) | [Fichiers d'exemple](samples/) |
| ESU SQL Server | [Documentation SQL en anglais](docs/English/sql/) | [Documentation SQL en français](docs/Français/sql/) | [Scripts SQL](Scripts/sql/) | [Fichiers d'exemple](samples/) |

<a id="contribution"></a>
## Contribution

Consultez [CONTRIBUTING.md](CONTRIBUTING.md) pour les exigences de développement, les commandes de validation et les instructions de contribution.

<a id="licence"></a>
## Licence

Ce projet est distribué sous licence MIT. Consultez le fichier [LICENSE](LICENSE).