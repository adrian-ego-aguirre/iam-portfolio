# Meridian Health Partners - JML automation settings (fictional lab environment)
# Paths that start with '.\' or '..\' are resolved relative to this config file's folder.
@{
    DomainDN        = 'DC=meridianhealth,DC=lab'
    UpnSuffix       = 'meridianhealth.lab'
    Company         = 'Meridian Health Partners'

    # OU layout (created by 00-Initialize-LabStructure.ps1)
    RootOU          = 'OU=Meridian,DC=meridianhealth,DC=lab'
    StaffOU         = 'OU=Staff,OU=Meridian,DC=meridianhealth,DC=lab'
    DisabledOU      = 'OU=Disabled Users,OU=Meridian,DC=meridianhealth,DC=lab'
    RoleGroupsOU    = 'OU=Roles,OU=Groups,OU=Meridian,DC=meridianhealth,DC=lab'
    ResourceGroupsOU= 'OU=Resources,OU=Groups,OU=Meridian,DC=meridianhealth,DC=lab'

    # Departments must match the HR feed 'Department' column and the role matrix.
    Departments     = @('Clinical', 'Administration', 'Billing', 'HumanResources', 'IT')

    # Prefix that identifies role groups. Users should only ever be direct members of ONE role group.
    RoleGroupPrefix = 'ROLE-'

    RoleMatrixPath  = '..\data\role-matrix.csv'
    LogDirectory    = '..\logs'
    ReportDirectory = '..\reports'

    # Length of generated initial / reset passwords
    PasswordLength  = 16
}
