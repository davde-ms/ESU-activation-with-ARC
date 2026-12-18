# SetSQLServerPAYGLicense.ps1

> [!WARNING]
> `PAYG` is an **Azure billing decision for the SQL Server software license**. It starts hourly Azure charges and applies to **every SQL Server instance on the host**, not only SQL Server 2014 or 2016. Only the license owner should choose it. Moving a `Paid` host to `PAYG` stops relying on its Software Assurance or SQL Server subscription; moving a `LicenseOnly` host starts software charges that didn't exist before. This script can't verify your entitlement or your contracts.

## Purpose and scope

`SetSQLServerPAYGLicense.ps1` switches `LicenseType` to `PAYG` on the existing `WindowsAgent.SqlServer` extension of Arc-enabled Windows machines, one host or a CSV batch at a time. It is the only script in this repository that changes an existing `LicenseType`, and it only ever writes `PAYG`.

Every target carries a `CurrentLicenseType`: the value (`Empty`, `Paid`, or `LicenseOnly`) that the license owner reviewed for that host. The script changes a host only while its live value still matches. It deliberately:

- **Changes nothing that wasn't reviewed.** A host whose live value differs from `CurrentLicenseType` fails preflight. A host that already uses `PAYG` is reported as `AlreadyCompliant`, so you can rerun a partially completed file.
- **Never enables or cancels ESUs.** It doesn't change `enableExtendedSecurityUpdates`. `PAYG` keeps an enrolled host eligible; use [SetSQLServerESUSubscription.ps1](SetSQLServerESUSubscription.md) separately to manage ESUs.
- **Never changes physical-core licenses.** It doesn't change `UsePhysicalCoreLicense` or any SQL Server license resource. Hosts that use a physical-core license are refused unless you confirm that the license is already billed as `PAYG`; see [Physical-core licenses](#physical-core-licenses-unlimited-virtualization).
- **Preserves every other public extension setting**, tags, and extension properties through a verified GET-merge-PUT. Protected settings are never copied.

It doesn't install the extension (see [InstallSQLServerArcExtension.ps1](InstallSQLServerArcExtension.md)), switch a host away from `PAYG`, manage native Azure VMs or Linux, change Azure tags, or manage Azure SQL resources. It supports global Azure endpoints only. To choose `Paid` or `LicenseOnly` for an empty value, use [SetSQLServerLicenseType.ps1](SetSQLServerLicenseType.md).

## When to use it

Microsoft documents these common reasons to move Arc-enabled SQL Server to pay-as-you-go:

- **Software Assurance or a SQL Server subscription ends.** "If your SQL Server instances are covered by a license with Software assurance or a subscription license, typically you want to transition to a pay-as-you-go Azure subscription immediately after the expiration time." The license type doesn't follow the contract: "Changing a licensing agreement doesn't change the license type configured for your SQL resources."
- **SPLA licensing moves to Azure billing.** Microsoft requires CSP-managed Azure subscriptions and recurring pay-as-you-go consent for this transition. See [Recurring PAYG consent](#recurring-payg-consent-csp-only).
- **The 180-day dual-use benefit during a migration to Azure.** Microsoft's first step is: "Enable pay-as-you-go on the source SQL Server instance after it's enabled by Arc."
- **An empty `LicenseType` for which the license owner chose `PAYG`.**

Microsoft also publishes [manage-payg-transition.ps1](https://github.com/microsoft/sql-server-samples/blob/master/samples/manage/manage-payg-transition/manage-payg-transition.ps1) and Azure Policy samples that switch whole subscriptions, resource groups, or tenants. This script instead changes only the hosts listed in your reviewed CSV.

## Impact by current value

| Current value | Typical situation | Impact of `PAYG` |
| --- | --- | --- |
| `Paid` | Standard or Enterprise core licenses with Software Assurance, or a SQL Server subscription, that are ending. | SQL Server software is billed hourly through Azure even while those licenses remain active. Switch when the coverage ends. |
| `LicenseOnly` | Perpetual license without Software Assurance, Server+CAL, SPLA, or free editions. | **New hourly software charges** through Azure. The host becomes eligible for Arc-enabled ESUs. |
| Empty | Onboarding left the value undefined (`Configuration needed`). | Hourly software charges begin; the host becomes eligible for Arc-enabled ESUs. |

For every value:

- Billing is based on the cores the operating system environment (OSE) can access, with Microsoft's documented four-core minimum, in addition to any ESU charges. Intermittent connectivity doesn't stop `PAYG` billing.
- If Enterprise edition is reported, the script warns that Microsoft states the extension "monitors software usage as Enterprise Core."
- If only free Developer, Evaluation, or Express editions are reported, the script warns that Microsoft documents `LicenseOnly` for free editions.
- Azure Arc-connected servers must check in at least once every 30 days; Microsoft states that this check-in is enforced starting June 2026.
- Stopping `PAYG` requires a separate `LicenseType` change that this script won't make.

<a id="physical-core-licenses-unlimited-virtualization"></a>

### Physical-core licenses (unlimited virtualization)

A VM licensed through a physical-core `SQLServerLicense` resource has `UsePhysicalCoreLicense` applied in its extension, and Microsoft requires its `LicenseType` to match the license's `billingPlan`. Microsoft states: "make sure to switch the SQL Server license billing plan from `Paid` to `PAYG` before switching the individual VMs in scope of the license to `PAYG`. This way you can ensure that the VMs are not individually billed."

The script can't read those license resources without broader permissions, so it relies on your confirmation:

1. In the Azure portal, select **Azure Arc**, then **SQL Server licenses** under **Data Services**, and switch every license covering the VMs to the `PAYG` billing plan.
2. Set `ConfirmPhysicalCoreLicensePayg` for those VMs. Without it, a VM with `UsePhysicalCoreLicense` applied fails preflight and nothing in the batch changes.

Microsoft states that `PAYG` on such a VM "doesn't trigger extra charges at the VM level, but it does ensure uninterrupted licensing and billing if the physical core license is deactivated or deleted." The unlimited virtualization benefit isn't available on infrastructure from the [listed providers](https://aka.ms/listedproviders); there, Microsoft charges the VM's virtual cores.

<a id="recurring-payg-consent-csp-only"></a>

### Recurring PAYG consent (CSP only)

`ConsentToRecurringPAYG` writes `ConsentToRecurringPAYG` with `Consented=true` and the current UTC `ConsentTimestamp`, the format Microsoft documents in [Recurring billing consent](https://learn.microsoft.com/sql/sql-server/azure-arc/manage-pay-as-you-go-transition?view=sql-server-ver17#recurring-billing-consent). Use it only for CSP-managed subscriptions:

- "New pay-as-you-go subscriptions aren't allowed without the consent."
- "Once registered, the consent property can't be changed without reinstalling the extension."
- After the consent time, a disconnection longer than 30 days activates recurring `PAYG` billing, including 30 days of backfilled charges.

An existing consent is never rewritten. A host that already uses `PAYG` isn't changed, so the script doesn't record consent on it. Without the switch, the script warns that CSP-managed subscriptions require it.

## Required order

1. Build the CSV with [SetSQLServerPAYGLicense.kql](../../../samples/SetSQLServerPAYGLicense.kql), or check individual hosts with [CheckSQLServerESUStatus.ps1](CheckSQLServerESUStatus.md).
2. The license owner reviews every host and its current value by using the table above, and removes any row that shouldn't move to `PAYG`.
3. For VMs that use a physical-core license, switch the license's billing plan to `PAYG` first, then confirm.
4. Run this script with `-DryRun` and review every warning.
5. Run it live. It sets `PAYG` and verifies that nothing else changed.
6. Rerun the query: switched hosts are no longer returned. Track charges in Microsoft Cost Management.

## Safeguards

- All parameter and CSV validation happens before authentication. Any invalid row rejects the whole file.
- `AcceptPaygBilling` is required for every host. `CurrentLicenseType` is required for every host and must be `Empty`, `Paid`, or `LicenseOnly`.
- Read-only preflight completes for every target before any PUT. It checks registered providers, a connected Windows Arc machine in `full` configuration mode that isn't an Azure VM, the exact extension identity, `Succeeded` provisioning, readable settings, the reviewed value, the physical-core setting, and SQL inventory. A preflight failure on any target starts no change.
- The request is refused if any setting other than `LicenseType` (and the requested consent) would change. After the PUT, the script verifies the result.
- Immediately before each PUT, the script reads the extension again. If the host was switched to `PAYG` in the meantime, it is reported as `AlreadyCompliant`; if its value no longer matches the reviewed one, or anything else changed since preflight, the host fails and isn't changed.
- There is no `-Force`, and the script never writes a value other than `PAYG`.

## Least-privilege role

Use the same roles as the other SQL scripts. Assign [SQL Server Arc ESU Reader](../../../Custom%20Roles/SQL%20Server%20Arc%20ESU%20Reader.json) at subscription scope and [SQL Server Arc ESU Operator](../../../Custom%20Roles/SQL%20Server%20Arc%20ESU%20Operator.json) on each target machine resource group. No permission on SQL Server license resources is needed.

## Authentication

Use exactly one path: `-userToken` with an unexpired `Get-AzAccessToken` object, or the complete `-tenantId`, `-appID`, `-clientSecret` service-principal set. Keep secrets outside CSV files and logs.

## Parameters

| Parameter | Required | Description |
| --- | --- | --- |
| `subscriptionId` | Single mode; optional CSV fallback | Subscription containing the Arc machine. |
| `serverResourceGroupName`, `ARCServerName` | Single mode | Existing target host. |
| `CurrentLicenseType` | Single mode | `Empty`, `Paid`, or `LicenseOnly`: the value reviewed for the host. The host is changed only if its live value still matches. |
| `AcceptPaygBilling` | Yes | Accepts hourly Azure billing for the SQL Server software license of the host. |
| `ConsentToRecurringPAYG` | Required for CSP-managed subscriptions | Records recurring PAYG consent when none is recorded. Don't use it for other offers. Irreversible without reinstalling the extension. |
| `ConfirmPhysicalCoreLicensePayg` | Hosts with `UsePhysicalCoreLicense` applied | Confirms that every SQL Server license covering the host uses the `PAYG` billing plan. Ignored, with a warning, on other hosts. |
| `csvFilePath` | CSV mode | Exact schema below. |
| `tenantId`, `appID`, `clientSecret`; `userToken` | Authentication dependent | Choose one authentication path. |
| `DryRun` | No | Full read-only preflight and warnings; no PUT. `Preview` alias. |
| `WhatIf`, `Confirm` | No | Standard high-impact `ShouldProcess` controls. |

Aliases: `sub` (`subscriptionId`), `srg` (`serverResourceGroupName`), `server` (`ARCServerName`), `csv` (`csvFilePath`), `s`, `secret`, `sec` (`clientSecret`), `token` (`userToken`), and `Preview` (`DryRun`).

## Examples

Preview a `Paid` host with a user token:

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

Preview a `LicenseOnly` host with a service principal:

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

## CSV input

Comma (`,`) and semicolon (`;`) delimiters are detected automatically from the required headers; no delimiter option is needed. Use one delimiter consistently, keep the exact column names below, and quote fields containing that delimiter, quotes, or line breaks (double embedded quotes). Files without data rows, missing required headers, or ambiguous delimiter interpretations are rejected before authentication. The comma-separated sample remains valid.

Start with [SetSQLServerPAYGLicense.csv](../../../samples/SetSQLServerPAYGLicense.csv). To build the file from Azure inventory, set the values at the top of [SetSQLServerPAYGLicense.kql](../../../samples/SetSQLServerPAYGLicense.kql), run it in Azure Resource Graph Explorer, and download the result as CSV:

- `IncludeEmpty`, `IncludePaid`, and `IncludeLicenseOnly` select the current values to return. Hosts already using `PAYG` are never returned, and `CurrentLicenseType` is filled from the live value.
- No rows are returned until `AcceptPaygBilling` is `TRUE`.
- `ConsentToRecurringPAYG` is written to every row; set it to `TRUE` only for CSP-managed subscriptions.
- Hosts that use a physical-core license are left out while `ConfirmPhysicalCoreLicensePayg` is `FALSE`. When you set it to `TRUE`, it is written only to those hosts' rows; remove any row whose license you haven't switched to `PAYG`.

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

All seven columns are required. A blank subscription uses the command fallback. `CurrentLicenseType` accepts `Empty`, `Paid`, or `LicenseOnly` (case-insensitive); a row with `PAYG` is rejected because the host needs no change. `AcceptPaygBilling` must be `TRUE` on every row. `ConsentToRecurringPAYG` and `ConfirmPhysicalCoreLicensePayg` accept only `TRUE`, `FALSE` (case-insensitive), or empty. Duplicate hosts are rejected. Unknown columns that resemble a license or billing field, such as `LicenseType`, are rejected; other unknown columns are warned about and ignored.

## Preview and execution safety

`-DryRun` completes preflight, prints every warning (host-wide scope, billing, previous license, edition, consent, ESU state, and physical-core license) with instances, host type, and detected cores, and sends no PUT. `-WhatIf` previews through `ShouldProcess`; `-Confirm` prompts for each host. A preflight failure on any target makes the other rows `NotStarted`. Live operations retry transient responses, accept trusted asynchronous polling URLs only, and verify the final settings.

## Output and exit semantics

Each result contains `RowNumber`, `SubscriptionId`, `ResourceGroupName`, `MachineName`, `MachineResourceId`, `ReviewedLicenseType`, `PreviousLicenseType`, `RequestedLicenseType`, `EffectiveLicenseType`, `ConsentToRecurringPAYGRecorded`, `PhysicalCoreLicenseApplied`, `EsuEnabled`, `HostType`, `DetectedCores`, `InstanceNames`, `Editions`, `OperationStatus`, `VerificationSucceeded`, and `Message`. `PreviousLicenseType` is `Empty` for an empty or missing value.

`OperationStatus` is `Succeeded`, `AlreadyCompliant`, `Previewed`, `Declined`, `Failed`, or `NotStarted`. Exit `0` means every row succeeded, was already compliant, or was previewed. Exit `1` means validation or authentication failed, or any row failed, was declined, or wasn't started.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| "not the reviewed CurrentLicenseType" | The host's value changed or the CSV is stale. Review the host again, rerun the query, and update the row only after a new licensing decision. |
| "AcceptPaygBilling must be TRUE" | Set it only after the license owner approves Azure billing for the SQL Server software license of every host in the file. |
| "CurrentLicenseType PAYG needs no change" | Remove the row; the host already uses `PAYG`. |
| "configured to use a physical-core license" | Switch every SQL Server license covering the VM to the `PAYG` billing plan first, then set `ConfirmPhysicalCoreLicensePayg`. |
| "UsePhysicalCoreLicense ... readable" | The script fails closed on an unexpected setting shape. Check the VM's SQL Server configuration in the Azure portal. |
| CSP subscription warning | Stop, and rerun with `ConsentToRecurringPAYG` only if the subscription is CSP-managed. |
| "changed after preflight" | Another process changed the extension. Run the script again to review current warnings. |

## References

- [Move SQL Server license agreement to pay-as-you-go subscription](https://learn.microsoft.com/sql/sql-server/azure-arc/manage-pay-as-you-go-transition?view=sql-server-ver17)
- [Automate the transition to pay-as-you-go SQL licensing at scale](https://learn.microsoft.com/sql/sql-server/manage-license-type-at-scale?view=sql-server-ver17)
- [Manage licensing and billing of SQL Server enabled by Azure Arc](https://learn.microsoft.com/sql/sql-server/azure-arc/manage-license-billing?view=sql-server-ver17)
- [Configure SQL Server enabled by Azure Arc](https://learn.microsoft.com/sql/sql-server/azure-arc/manage-configuration?view=sql-server-ver17)
- [SQL Server enabled by Azure Arc FAQ](https://learn.microsoft.com/sql/sql-server/azure-arc/faq?view=sql-server-ver17)
- [Microsoft sample: manage-payg-transition.ps1](https://github.com/microsoft/sql-server-samples/blob/master/samples/manage/manage-payg-transition/manage-payg-transition.ps1)
- [Microsoft sample: modify-arc-sql-license-type.ps1](https://github.com/microsoft/sql-server-samples/tree/master/samples/manage/azure-arc-enabled-sql-server/modify-license-type)

API versions used by this script: `Microsoft.HybridCompute` machines and extensions `2026-07-15`, `Microsoft.AzureArcData/sqlServerInstances` `2026-01-01`, and provider registration `2021-04-01`.
