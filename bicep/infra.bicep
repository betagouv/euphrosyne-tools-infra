// version 2.0

@description('Location')
param location string = 'westeurope'

@description('Resource prefix')
param resourcePrefix string = 'euphrosyne-01'

@description('Name for the Virtual Network')
param vnetName string = '${resourcePrefix}-vm-vnet'

@description('Name for the Virtual Subnet')
param subnetName string = '${resourcePrefix}-vm-subnet'

@description('Resource group containing the Virtual Network and Subnet')
param subnetResourceGroupName string = resourceGroup().name

@description('Name of the virtual machine.')
param vmName string = 'simple-vm'

@description('Project folder name in Azure Fileshare: lowercase letters, digits and single hyphens')
@minLength(1)
@maxLength(255)
param fileShareProjectFolder string = vmName

@allowed([
  'Standard_B8ms'
  'Standard_B20ms'
  'Standard_E16s_v5'
  'Standard_NV12ads_A10_v5'
])
@description('VM Size, can be Standard_B8ms, Standard_B20ms, Standard_E16s_v5, or Standard_NV12ads_A10_v5')
param vmSize string = 'Standard_B8ms'

@description('Name of account using the VM: letters, digits, dots, hyphens and underscores')
@minLength(1)
@maxLength(20)
param accountName string

@secure()
@description('Password of account using the VM')
@minLength(1)
@maxLength(127)
param accountPassword string

@description('Availibility zones')
param zones array = ['3']

@description('Image gallery to fetch the vm image')
param imageGallery string = 'euphrostgvmimagegallery'

@description('Image definition')
param imageDefinition string = 'euphro-stg-base-win-vm-image'

@description('Version used for the image, default to latest')
param imageVersion string = 'latest'

@allowed([
  'Standard'
  'TrustedLaunch'
])
@description('VM security type, must match the SecurityType feature of the image definition')
param securityType string = 'Standard'

@description('FileShare name')
@minLength(3)
@maxLength(63)
param fileShareName string

@description('Storage account name')
@minLength(3)
@maxLength(24)
param storageAccountName string

var defaultTags = {
  vmName: vmName
  fromTemplate: 'true'
}

// Windows VMs support only one Microsoft.Compute.CustomScriptExtension handler.
// Capture updates this same extension resource to run pre-capture cleanup.
var customScriptExtensionName = 'mountedDriveManagementExtension'

resource storageAccount 'Microsoft.Storage/storageAccounts@2022-05-01' existing = {
  name: storageAccountName
}

// Settings for mountDrive.ps1, passed as one base64-encoded JSON argument so
// that no character in them is interpreted by the command line. The script
// decodes and validates them.
var mountDriveSettings = {
  fileShare: fileShareName
  storageAccount: storageAccount.name
  storageAccountAccessKey: storageAccount.listKeys().keys[0].value
  fileShareProjectFolder: fileShareProjectFolder
  accountName: accountName
  accountPassword: accountPassword
}

resource nic 'Microsoft.Network/networkInterfaces@2022-01-01' = {
  name: '${resourcePrefix}-vm-nic-${vmName}'
  location: location
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig-01'
        properties: {
          privateIPAllocationMethod: 'Dynamic'
          subnet: {
            id: resourceId(subnetResourceGroupName, 'Microsoft.Network/virtualNetworks/subnets', vnetName, subnetName)
          }
        }
      }
    ]
  }
  tags: defaultTags
}

resource vm 'Microsoft.Compute/virtualMachines@2022-03-01' = {
  name: '${resourcePrefix}-vm-${vmName}'
  location: location
  properties: {
    hardwareProfile: {
      vmSize: vmSize
    }
    securityProfile: securityType == 'TrustedLaunch' ? {
      securityType: 'TrustedLaunch'
      uefiSettings: {
        secureBootEnabled: true
        vTpmEnabled: true
      }
    } : null
    storageProfile: {
      osDisk: {
        createOption: 'fromImage'
        osType: 'Windows'
        managedDisk: {
          storageAccountType: 'Premium_LRS'
        }
        deleteOption: 'Delete'
      }
      imageReference: {
        id: resourceId('Microsoft.Compute/galleries/images/versions', imageGallery, imageDefinition, imageVersion)
      }
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: nic.id
          properties: {
            deleteOption: 'Delete'
          }
        }
      ]
    }
    licenseType: 'Windows_Client'
  }
  zones: zones
  tags: defaultTags

  resource vmCustomScriptExtension 'extensions@2022-08-01' = {
    name: customScriptExtensionName
    location: location
    properties: {
      settings: any({
        fileUris: [
          'https://raw.githubusercontent.com/betagouv/euphrosyne-tools-infra/2dd58070f45612d6b9876384a473642180f9e02d/bicep/mountDrive.ps1'
        ]
      })
      protectedSettings: any({
        commandToExecute: 'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File .\\mountDrive.ps1 -SettingsBase64 ${base64(string(mountDriveSettings))}'
      })
      publisher: 'Microsoft.Compute'
      type: 'CustomScriptExtension'
      typeHandlerVersion: '1.10'
    }
  }
}

output privateIPVM string = nic.properties.ipConfigurations[0].properties.privateIPAddress
