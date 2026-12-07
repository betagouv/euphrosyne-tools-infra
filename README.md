# euphrosyne-tools-infra

Infrastructure as Code de mise à disposition des outils aux chercheurs NewAGLAE

## TLDR

```
terraform init -backend-config="key=<staging|production>.tfstate" -backend-config="access_key=<access_key>"
terraform apply
```

❗️ If switching to another between staging & production environment, add `-reconfigure` flag to `terraform init ...`.

❗️ Create variable files to store your variables and pass it to terraform with `-var-file=./euphrosyne.staging.tfvars`.

## Authentification avec Azure

Cette documentation est un condensé du tutoriel [Terraform Azure Example](https://learn.hashicorp.com/tutorials/terraform/azure-build?in=terraform/azure-get-started).

### 1. Paramétrage de la CLI d'Azure

Dans un premier temps, la commande suivante permet de s'authentifier via le navigateur et de paramétrer le compte à utiliser.

```
az login
```

Cette commande retourne une liste d'informations sur les différentes souscriptions Azure disponibles.

Sélectionnez parmi-elles l'`id` de la souscription à utiliser et utilisez la commande suivante pour l'utiliser avec Azure CLI.

```
az account set --subscription "<ID>"
```

### 2. Authentification via un _Service Principal_ d'Azure pour autoriser Terraform

Si ce n'est pas fait, créer un Service Principal sur le portail Azure comme expliqué ici : https://learn.hashicorp.com/tutorials/terraform/azure-build?in=terraform/azure-get-started#create-a-service-principal

Puis, ajouter les variables d'envronnement :

```
export ARM_CLIENT_ID="<APPID_VALUE>"
export ARM_CLIENT_SECRET="<PASSWORD_VALUE>"
export ARM_SUBSCRIPTION_ID="<SUBSCRIPTION_ID>"
export ARM_TENANT_ID="<TENANT_VALUE>"
```

Ces variables seront utilisées lors de l'exécution de la commande `terraform apply`. Le paramétrage du backet et `terraform init` utilise la `access_key` (voir section Initalisation de Terraform).

## Préparation du `backend` azurem pour Terraform

Un [backend](https://www.terraform.io/language/settings/backends/configuration) définit où Terraform sauvegarde l'état des ressources qu'il gère.
Nous stockons cette information sur un containeur dédié chez Azure.

Le backend est défini dans le fichier `main.tf` dans le block `backend "azurerm" { ... }`.

Voici les étapes pour préparer ce stockage :

1. Créer le groupe de ressource / resource group. Par défaut, il doit se nommer `Euphrosyne_tfstate`.
2. Créer le compte de stockage / account storage. Par défaut, il doit se nommer `euphrosynetfstate`.
3. Créer le container `tfstate`.

Tout est prêt pour initialiser Terraform. Avec cette configuration, nous pouvons lui passer le paramètre `key` du backend azurem pour gérer différents environnements.

Voir la documentation [partial configuration](https://www.terraform.io/language/settings/backends/configuration#partial-configuration) sur les backends Terraform pour les différentes manières de configurer le backend azurem.

## Initalisation de Terraform

Pour initialiser terraform, lancez la commande suivante, en passant l'environnement `staging` ou `production`.

```
terraform init -backend-config="key=<staging|production>.tfstate" -backend-config="access_key=<access_key>"
```

Le paramètre `access_key` sert à authentfier Terraform auprès du compte de stockage lors de l'écriture du `state`. Voir le lien suivant pour la récupérer : https://learn.microsoft.com/en-us/azure/storage/common/storage-account-keys-manage?tabs=azure-portal#view-account-access-keys

## Paramétrage de la base de données Guacamole

Référence : [documentation Guacamole](https://guacamole.apache.org/doc/gug/guacamole-docker.html#initializing-the-mysql-database)

Une fois la base de données mysql pour Guacamole lancée, il est nécessaire de lancer un script mysql pour l'initialiser.

Le script peut être généré localement :

```
docker run --rm guacamole/guacamole /opt/guacamole/bin/initdb.sh --mysql > initdb.sql
```

D'une machine ou la base de données est accessible, lancez ensuite la commande suivante :

```
sudo mysql --host="{DB_HOST}" --user="euphrosyne" --password="{PASSWORD}" --database="guacamole" < initdb.sql
```

## Mettre à jour le template Bicep

```bash
az ts create --name vmSpec --version "[version]" --resource-group [resourceGroupeName] --location "[location]" --template-file "./bicep/infra.bicep"
```

## VM security type

`bicep/infra.bicep` takes a `securityType` parameter, `Standard` by default. A VM must match the `SecurityType` feature of its image definition, otherwise Azure refuses the deployment. When a `vmSpec` version declares this parameter, `euphrosyne-tools-api` reads the feature from the image definition and passes the value on deploy.

This feature cannot be changed on an existing image definition.

## Provisioning a Windows VM desktop user and project drive

`bicep/infra.bicep` runs `bicep/mountDrive.ps1` with the Azure Custom Script Extension to prepare the Windows desktop user and mount one Azure Files project folder as `Z:`.

The template passes the script's settings (file share, storage account, project folder, desktop account) as a single `-SettingsBase64` argument: a base64-encoded JSON object, so that no character in these values is interpreted by the command line. The script decodes it and rejects any value outside its expected format before using it:

| Setting | Accepted values |
| --- | --- |
| `storageAccount` | 3 to 24 lowercase letters or digits |
| `fileShare` | 3 to 63 lowercase letters, digits or single hyphens |
| `fileShareProjectFolder` | lowercase letters, digits or single hyphens, as produced by slugifying the project name |
| `accountName` | 1 to 20 letters, digits, dots, hyphens or underscores, not starting with a dot or a hyphen |
| `accountPassword` | 1 to 127 characters, no control characters |

Mounted path:

```text
\\<storage-account>.file.core.windows.net\<file-share>\projects\<fileShareProjectFolder>
```

The extension creates or updates the local desktop user, enables it, and adds it to `Users` and `Remote Desktop Users`. It does not change its `Administrators` membership: on base images, `euphrosyne` is the built-in Administrator, which Windows cannot remove from this group. Existing profiles are preserved.

The extension installs `C:\ProgramData\Euphrosyne\MountDriveAtLogon.ps1` and registers the `EuphrosyneMountDrive` scheduled task for the exact desktop account, for example `TOMOGRAPHIE\euphrosyne`. The task mounts it when the user logs on, using a non-elevated interactive session. The task cleans stale mappings, waits for TCP `445`, saves the Azure Files credential with `cmdkey`, maps with `/persistent:no`, and logs to `C:\ProgramData\Euphrosyne\Logs\MountDriveAtLogon.log`.

## Guacamole client address

Guacamole runs behind the App Service front end, so Tomcat only sees the front end's address. `terraform/guacamole.tf` enables Tomcat's `RemoteIpValve` (`REMOTE_IP_VALVE_ENABLED`) and reads the client address from the `X-Client-IP` header, which the front end sets and overwrites. Guacamole's login ban, enabled by default in the `guacamole/guacamole` image, then applies to each client address instead of to all users at once.

To check after a deployment: the Guacamole logs (App Service log stream) show the client's public address for failed logins, not an internal address.

## Network security groups

`terraform/network_security_groups.tf` attaches an NSG to the VM subnets, the guacd subnet and the MySQL subnet. Without them, Azure allows all traffic inside the VNet and its peerings.

Allowed flows inside the VNet:

| From | To | Port |
| --- | --- | --- |
| Guacamole web app subnet | guacd | TCP `4822` |
| Guacamole web app subnet | MySQL | TCP `3306` |
| guacd subnet | VMs, in every regional VM subnet | TCP `3389` |

All other traffic coming from the VNet is denied, and VMs cannot open connections to the VNet: a project VM cannot reach another VM, guacd or MySQL. Traffic from VMs to Azure Storage and Internet is not restricted by these rules. The MySQL initialisation script above must therefore run from the Guacamole subnet, or after a temporary rule.

## Security alerts

`terraform/alerts.tf` sends two kinds of alerts by email, for the resource group managed by Terraform:

- Microsoft Defender for Cloud security alerts, except informational ones, which do not reach the activity log;
- role assignments created, updated or deleted on the group or its resources. Assignments made at the subscription level are not covered.

Set `alert_email_addresses` in the production variable file to create them. They are not created while the list is empty:

```
alert_email_addresses = ["someone@example.org"]
```

## Troubleshooting / Résolution des problèmes

> A resource with the ID "/subscriptions/ID/resourceGroups/RG" already exists - to be managed via Terraform this resource needs to be imported into the State.

Le Resource Group existe déjà et doit être importé par terraform avant d'être utilisé.

`terraform import azurerm_resource_group.rg /subscriptions/<SUBSCRIPTION_ID>/resourceGroups/<RESOURCE_GROUP_NAME>`

> The subscription is not registered to use namespace 'X.Y'.

Ajouter les resource providers à la souscription. https://learn.microsoft.com/en-us/azure/azure-resource-manager/management/resource-providers-and-types#register-resource-provider-1
Les resource providers nécessaires sont :

```
Microsoft.KeyVault
Microsoft.Web
Microsoft.Compute
Microsoft.ContainerInstance
Microsoft.DBforMySQL
```

> Guacamole ne peut pas se connecter à la base de données.

Il est parfois nécessaire de lancer une deuxième fois pour les subnets se configures correctement.
Lancez la commande `terraform plan` pour voir s'il y a des changements à apporter à l'infrastructure.

> │ Error: making Read request on Azure KeyVault Secret euphro-prod-sql-secret-password: keyvault.BaseClient#GetSecret: Failure responding to request: StatusCode=403 -- Original Error: autorest/azure: Service returned an error. Status=403 Code="Forbidden" Message="The user, group or application 'appid=APPID;oid=OID;iss=ISS' does not have secrets get permission on key vault 'KEY_VAULT_NAME;location=westeurope'. For help resolving this issue, please see https://go.microsoft.com/fwlink/?linkid=2125287" InnerError={"code":"AccessDenied"}

Il faut restaurer les permissions de la policy du key vault:

```
az keyvault set-policy \
 --name KEY_VAULT_NAME \
 --object-id OID \
 --secret-permissions get list set delete backup restore recover purge
```
