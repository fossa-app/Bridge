<#
.Synopsis
    Build script

.Description
    TASKS AND REQUIREMENTS
    Initialize and Clean repository
    Restore packages, workflows, tools
    Format code
    Build projects and the solution
    Run Tests
    Pack
    Publish
#>

#requires -Version 7.4
#requires -PSEdition Core

[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute(
    'PSReviewUnusedParameter', '', Justification = 'Parameter is used actually.')]
param(
    # Build Version
    [Parameter()]
    [string]
    $Version,
    # Build Instance
    [Parameter()]
    [string]
    $Instance,
    # Fast mode
    [Parameter()]
    [switch]
    $Fast
)

Set-StrictMode -Version Latest

function Update-FableNullableReferenceTypes {
    param(
        [Parameter(Mandatory = $true)]
        [string]
        $ProjectPath,
        [Parameter(Mandatory = $true)]
        [string]
        $FableOutputPath
    )

    $projectFolder = Split-Path -Path $ProjectPath -Parent
    [xml]$projectXml = Get-Content -Path $ProjectPath -Raw
    $nullableFieldsByType = @{}

    foreach ($compileItem in $projectXml.SelectNodes('//Compile')) {
        $sourcePath = Join-Path -Path $projectFolder -ChildPath $compileItem.Include
        if (-not (Test-Path -Path $sourcePath)) {
            continue
        }

        $currentType = $null

        foreach ($line in Get-Content -Path $sourcePath) {
            if ($line -match '^\s*type\s+([A-Za-z_][A-Za-z0-9_''`]*)') {
                $currentType = $Matches[1] -replace '`.*$', ''
            }

            if ($currentType -and ($line -match '^\s*\{?\s*([A-Za-z_][A-Za-z0-9_]*)\s*:\s*(?!Nullable<)(.+?)\s*\|\s*null\b')) {
                if (-not $nullableFieldsByType.ContainsKey($currentType)) {
                    $nullableFieldsByType[$currentType] = [System.Collections.Generic.HashSet[string]]::new()
                }

                [void]$nullableFieldsByType[$currentType].Add($Matches[1])
            }
        }
    }

    if ($nullableFieldsByType.Count -eq 0) {
        return
    }

    foreach ($typescriptFile in Get-ChildItem -Path $FableOutputPath -Filter '*.ts' -Recurse -File) {
        $currentType = $null
        $fileChanged = $false
        $usesNullable = $false
        $usesNonNullValue = $false
        $updatedLines = foreach ($line in Get-Content -Path $typescriptFile.FullName) {
            $updatedLine = $line

            if ($updatedLine -match '^\s*export\s+class\s+([A-Za-z_][A-Za-z0-9_$]*)\b') {
                $currentType = $Matches[1] -replace '\$.*$', ''
            }

            if ($currentType -and $nullableFieldsByType.ContainsKey($currentType)) {
                foreach ($fieldName in $nullableFieldsByType[$currentType]) {
                    $escapedFieldName = [regex]::Escape($fieldName)

                    $fieldPattern = "^(\s*readonly\s+$escapedFieldName\s*:\s*)(?!Nullable<)([^;]+)(;.*)$"
                    if ($updatedLine -match $fieldPattern) {
                        $updatedLine = [regex]::Replace($updatedLine, $fieldPattern, '$1Nullable<$2>$3')
                        $fileChanged = $true
                        $usesNullable = $true
                    }

                    if ($updatedLine -match '^\s*constructor\(') {
                        $parameterPattern = "(\b$escapedFieldName\s*:\s*)(?!Nullable<)([^,)]+)"
                        $nextLine = [regex]::Replace($updatedLine, $parameterPattern, '$1Nullable<$2>')

                        if ($nextLine -ne $updatedLine) {
                            $updatedLine = $nextLine
                            $fileChanged = $true
                            $usesNullable = $true
                        }
                    }
                }
            }

            $nonNullValuePattern = 'UrlPart_op_Implicit_Z721C83C5\((?!nonNullValue\()([A-Za-z_][A-Za-z0-9_]*\.[A-Za-z_][A-Za-z0-9_]*)\)'
            $nextLine = [regex]::Replace($updatedLine, $nonNullValuePattern, 'UrlPart_op_Implicit_Z721C83C5(nonNullValue($1))')

            if ($nextLine -ne $updatedLine) {
                $updatedLine = $nextLine
                $fileChanged = $true
                $usesNonNullValue = $true
            }

            $updatedLine
        }

        if ($fileChanged) {
            if ($usesNullable -and -not ($updatedLines -match 'import\s+\{[^}]*\bNullable\b[^}]*\}\s+from\s+"@fable-org/fable-library-ts/Util\.ts"')) {
                $updatedLines = foreach ($line in $updatedLines) {
                    if ($line -match '^(import\s+\{)([^}]+)(\}\s+from\s+"@fable-org/fable-library-ts/Util\.ts";)$') {
                        "$($Matches[1])$($Matches[2]), Nullable $($Matches[3])"
                    }
                    else {
                        $line
                    }
                }
            }

            if ($usesNonNullValue -and -not ($updatedLines -match 'import\s+\{[^}]*\bnonNullValue\b[^}]*\}\s+from\s+"@fable-org/fable-library-ts/Option\.ts"')) {
                $updatedLines = foreach ($line in $updatedLines) {
                    if ($line -match '^(import\s+\{)([^}]+)(\}\s+from\s+"@fable-org/fable-library-ts/Option\.ts";)$') {
                        "$($Matches[1])$($Matches[2]), nonNullValue $($Matches[3])"
                    }
                    else {
                        $line
                    }
                }
            }

            Set-Content -Path $typescriptFile.FullName -Value $updatedLines
        }
    }
}

# Synopsis: Initialize folders and variables
Task Init {
    $trashFolder = Join-Path -Path . -ChildPath '.trash'
    $trashFolder = Join-Path -Path $trashFolder -ChildPath $Instance
    New-Item -Path $trashFolder -ItemType Directory | Out-Null
    $trashFolder = Resolve-Path -Path $trashFolder

    $buildArtifactsFolder = Join-Path -Path $trashFolder -ChildPath 'artifacts'
    New-Item -Path $buildArtifactsFolder -ItemType Directory | Out-Null

    $distArtifactsFolder = Join-Path -Path $buildArtifactsFolder -ChildPath 'dist'
    New-Item -Path $distArtifactsFolder -ItemType Directory | Out-Null

    $fableOutputArtifactsFolder = Join-Path -Path $buildArtifactsFolder -ChildPath 'fable_output'
    New-Item -Path $fableOutputArtifactsFolder -ItemType Directory | Out-Null

    $state = [PSCustomObject]@{
        NextVersion                = $null
        TrashFolder                = $trashFolder
        BuildArtifactsFolder       = $buildArtifactsFolder
        DistArtifactsFolder        = $distArtifactsFolder
        FableOutputArtifactsFolder = $fableOutputArtifactsFolder
        NuGetPackagePath           = $null
        NPMPackagePath             = $null
    }

    $state | Export-Clixml -Path ".\.trash\$Instance\state.clixml"
    print White ($state | Out-String)
}

# Synopsis: Clean previous build leftovers
Task Clean Init, {
    Get-ChildItem -Directory
    | Where-Object { -not $_.Name.StartsWith('.') }
    | ForEach-Object { Get-ChildItem -Path $_ -Recurse -Directory }
    | Where-Object { ( $_.Name -eq 'bin') -or ( $_.Name -eq 'obj') }
    | ForEach-Object { Remove-Item -Path $_ -Recurse -Force }
}

# Synopsis: Ensure Central Package Versions compliance
Task EnsureCentralPackageVersions Clean, {

    $projectFiles = Get-ChildItem -Path . `
        -Recurse `
        -Include *.csproj, *.fsproj, *.vbproj `
        -File

    $violations = @()

    foreach ($projectFile in $projectFiles) {
        try {
            [xml]$xml = Get-Content $projectFile.FullName -Raw
        }
        catch {
            throw "Failed to parse XML: $($projectFile.FullName)"
        }

        $ns = New-Object System.Xml.XmlNamespaceManager($xml.NameTable)
        $ns.AddNamespace('msb', $xml.DocumentElement.NamespaceURI)

        $nodes = $xml.SelectNodes('//*[@VersionOverride]', $ns)

        foreach ($node in $nodes) {
            $violations += [PSCustomObject]@{
                File  = $projectFile.FullName
                Node  = $node.Name
                Value = $node.GetAttribute('VersionOverride')
            }
        }
    }

    if ($violations.Count -gt 0) {
        throw "VersionOverride attributes are not allowed. File: $($violations[0].File) Node: <$($violations[0].Node)>"
    }
}

# Synopsis: Restore workloads
Task RestoreWorkloads Clean, {
    Exec { dotnet workload restore }
}

# Synopsis: Restore tools
Task RestoreTools Clean, {
    Exec { dotnet tool restore }
}

# Synopsis: Restore NuGet packages
Task RestoreNuGetPackages Clean, EnsureCentralPackageVersions, {
    $solution = Resolve-Path -Path 'Bridge.slnx'
    Exec { dotnet restore $solution }
}

# Synopsis: Restore NPM packages
Task RestoreNPMPackages Clean, {
    Exec { npm ci }
}

# Synopsis: Restore PowerShell modules
Task RestorePowerShellModules Clean, {
    if (-not (Get-Module -ListAvailable -Name PSScriptAnalyzer)) {
        Install-Module -Name PSScriptAnalyzer -Force -Scope CurrentUser
    }
}

# Synopsis: Restore
Task Restore RestoreWorkloads, RestoreTools, RestorePowerShellModules, RestoreNuGetPackages, RestoreNPMPackages

# Synopsis: Scan with DevSkim for security issues
Task DevSkim Restore, {
    $state = Import-Clixml -Path ".\.trash\$Instance\state.clixml"
    $trashFolder = $state.TrashFolder
    $sarifFile = Join-Path -Path $trashFolder -ChildPath 'DevSkim.sarif'
    Exec { dotnet tool run devskim analyze --source-code . --output-file $sarifFile }
    Exec { dotnet tool run devskim fix --source-code . --sarif-result $sarifFile --all }
}

# Synopsis: Format XML Files
Task FormatXmlFiles Clean, {
    $xmlIncludes = @(
        '*.xml', '*.config', '*.props', '*.targets', '*.nuspec',
        '*.resx', '*.ruleset', '*.vsixmanifest', '*.vsct', '*.xlf',
        '*.csproj', '*.fsproj', '*.vbproj', '*.slnx'
    )
    Get-ChildItem -Include $xmlIncludes -Recurse -File
    | Where-Object { -not (git check-ignore $PSItem) }
    | ForEach-Object {
        print White "Formatting XML File: $PSItem"
        $content = Get-Content -Path $PSItem -Raw
        $xml = [xml]$content
        $xmlSettings = New-Object System.Xml.XmlWriterSettings
        $xmlSettings.Encoding = [System.Text.UTF8Encoding]::new($false)
        $xmlSettings.Indent = $true
        $xmlSettings.IndentChars = "  "
        $xmlSettings.OmitXmlDeclaration = ($xml.FirstChild.NodeType -ne [System.Xml.XmlNodeType]::XmlDeclaration)
        $writer = [System.Xml.XmlWriter]::Create((Convert-Path $PSItem), $xmlSettings)
        try {
            $xml.Save($writer)
        }
        finally {
            $writer.Dispose()
        }
    }
}

# Synopsis: Format JSON Files
Task FormatJsonFiles Clean, {
    $serOptions = [System.Text.Json.JsonSerializerOptions]@{
        WriteIndented = $true
    }

    Get-ChildItem -Include *.json, *.json5, *.webmanifest -Recurse -File
    | Where-Object { -not (git check-ignore $PSItem) }
    | Where-Object { $_.Name -notin 'package-lock.json', 'tsconfig.json' }
    | ForEach-Object {
        print White "Formatting JSON File: $PSItem"
        $content = Get-Content -Path $PSItem -Raw
        $json = [System.Text.Json.Nodes.JsonNode]::Parse($content)
        $formatted = $json.ToJsonString($serOptions)
        Set-Content -Path $PSItem.FullName -Value $formatted
    }
}

# Synopsis: Format PowerShell Files
Task FormatPowerShellFiles RestorePowerShellModules, {
    Get-ChildItem -Include *.ps1, *.psm1, *.psd1 -Recurse -File
    | Where-Object { -not (git check-ignore $PSItem) }
    | ForEach-Object {
        print White "Formatting PowerShell File: $PSItem"
        $content = Get-Content -Path $PSItem -Raw
        $formatted = Invoke-Formatter -ScriptDefinition $content
        if ($null -ne $formatted -and $content -ne $formatted) {
            Set-Content -Path $PSItem.FullName -Value $formatted -NoNewline
        }
    }
}

# Synopsis: Format Fantomas
Task FormatFantomas Restore, {
    $solution = Resolve-Path -Path 'Bridge.slnx'
    Exec { dotnet fantomas . }
}

# Synopsis: Format
Task Format -If { -not $Fast } Restore, FormatPowerShellFiles, FormatXmlFiles, FormatJsonFiles, FormatFantomas

# Synopsis: Estimate Next Version
Task EstimateVersion Restore, {
    $state = Import-Clixml -Path ".\.trash\$Instance\state.clixml"
    if ($Version) {
        $state.NextVersion = [System.Management.Automation.SemanticVersion]$Version
    }
    else {
        $gitversion = Exec { dotnet tool run dotnet-gitversion } | ConvertFrom-Json
        $state.NextVersion = [System.Management.Automation.SemanticVersion]::Parse($gitversion.SemVer)
    }

    $state | Export-Clixml -Path ".\.trash\$Instance\state.clixml"
    print White "Next version estimated to be $($state.NextVersion)"
    print White ($state | Out-String)
}

# Synopsis: Validate Next Version
Task ValidateVersion EstimateVersion, {
    $state = Import-Clixml -Path ".\.trash\$Instance\state.clixml"
    $nextVersion = [System.Management.Automation.SemanticVersion]::New(
        $state.NextVersion.Major, $state.NextVersion.Minor,
        $state.NextVersion.Patch, $state.NextVersion.PreReleaseLabel)

    $gitTags = git tag
    $gitTagVersions = $gitTags | ForEach-Object { [System.Management.Automation.SemanticVersion]::Parse($_) }
    $gitTagVersions = $gitTagVersions | Sort-Object -Descending
    $latestTagVersion = $gitTagVersions | Select-Object -First 1

    if ($nextVersion -lt $latestTagVersion) {
        throw "Next Release version '$nextVersion' should be greater than or equal to '$latestTagVersion'"
    }
}

# Synopsis: Build Project
Task BuildProject EstimateVersion, {
    $state = Import-Clixml -Path ".\.trash\$Instance\state.clixml"
    $project = Resolve-Path -Path 'src/Bridge/Bridge.fsproj'
    $nextVersion = $state.NextVersion

    Exec { dotnet build $project /v:m --configuration Release /p:version=$nextVersion }
}

# Synopsis: Build
Task Build Format, BuildProject, {
    $solution = Resolve-Path -Path 'Bridge.slnx'
    Exec { dotnet build $solution --configuration Release }
}

# Synopsis: Unit Test
Task UnitTest Build, {
    $project = Resolve-Path -Path 'tests/Bridge.Tests/Bridge.Tests.fsproj'
    Exec { dotnet run --project $project --configuration Release }
}

# Synopsis: Functional Test
Task FunctionalTest Build, {
}

# Synopsis: Integration Test
Task IntegrationTest Build, {
    if (-not $env:CI) {
    }
}

# Synopsis: Test
Task Test UnitTest, FunctionalTest, IntegrationTest

# Synopsis: Pack NuGet package
Task PackNuGet Build, Test, {
    $state = Import-Clixml -Path ".\.trash\$Instance\state.clixml"
    $buildArtifactsFolder = $state.BuildArtifactsFolder
    $nextVersion = $state.NextVersion
    $projectPath = Resolve-Path -Path 'src/Bridge/Bridge.fsproj'

    Exec { dotnet pack $projectPath /v:m /p:Configuration=Release /p:version=$nextVersion --output $buildArtifactsFolder }

    $nugetPackage = Get-ChildItem -Path $buildArtifactsFolder -Filter '*.nupkg' | Select-Object -First 1

    $state.NuGetPackagePath = $nugetPackage.FullName

    $state | Export-Clixml -Path ".\.trash\$Instance\state.clixml"
    print White ($state | Out-String)
}

# Synopsis: Pack NPM package
Task PackNPM Build, Test, {
    $state = Import-Clixml -Path ".\.trash\$Instance\state.clixml"
    $buildArtifactsFolder = $state.BuildArtifactsFolder
    $distArtifactsFolder = $state.DistArtifactsFolder
    $fableOutputArtifactsFolder = $state.FableOutputArtifactsFolder
    $nextVersion = $state.NextVersion
    $projectPath = Resolve-Path -Path 'src/Bridge/Bridge.fsproj'

    Exec { dotnet fable $projectPath --outDir $fableOutputArtifactsFolder --language typescript --fableLib @fable-org/fable-library-ts }
    Update-FableNullableReferenceTypes -ProjectPath $projectPath -FableOutputPath $fableOutputArtifactsFolder
    Exec { npm version $nextVersion --no-git-tag-version --allow-same-version }
    Exec { npm install }

    $baseTsConfig = (Resolve-Path .\tsconfig.json).Path.Replace('\', '/')
    $tempTsConfigPath = Join-Path -Path $buildArtifactsFolder -ChildPath 'tsconfig.build.json'
    $fablePattern = "$($fableOutputArtifactsFolder.Replace('\', '/'))/**/*"
    $distPath = $distArtifactsFolder.Replace('\', '/')
    $fablePath = $fableOutputArtifactsFolder.Replace('\', '/')

    $tempTsConfig = @"
{
  `"extends`": `"$baseTsConfig`",
  "compilerOptions": {
    "outDir": "$distPath",
    "rootDir": "$fablePath",
    "noEmit": false,
    "allowImportingTsExtensions": false,
    "rewriteRelativeImportExtensions": true
  },
  `"include`": [
    `"$fablePattern`"
  ],
  `"exclude`": []
}
"@
    Set-Content -Path $tempTsConfigPath -Value $tempTsConfig

    Exec { npm run build -- --project $tempTsConfigPath }

    $packageJsonPath = Resolve-Path -Path 'package.json'
    $packageJsonContent = Get-Content -Path $packageJsonPath -Raw | ConvertFrom-Json
    $packageJsonContent.version = $nextVersion.ToString()

    $packageJsonContent | ConvertTo-Json -Depth 10 | Set-Content -Path (Join-Path -Path $distArtifactsFolder -ChildPath 'package.json')

    Get-ChildItem -Path 'README.md', 'LICENSE' -File | Copy-Item -Destination $distArtifactsFolder

    Exec { npm version '1.0.0' --no-git-tag-version --allow-same-version }

    Exec { npm pack $distArtifactsFolder --pack-destination $buildArtifactsFolder }

    $npmPackage = Get-ChildItem -Path $buildArtifactsFolder -Filter '*.tgz' | Select-Object -First 1

    $state.NPMPackagePath = $npmPackage.FullName

    $state | Export-Clixml -Path ".\.trash\$Instance\state.clixml"
    print White ($state | Out-String)
}

# Synopsis: Pack
Task Pack PackNuGet, PackNPM

# Synopsis: Publish NuGet package
Task PublishNuGet PackNuGet, ValidateVersion, {
    $state = Import-Clixml -Path ".\.trash\$Instance\state.clixml"
    $nugetPackagePath = $state.NuGetPackagePath

    if ($null -eq $env:NUGET_API_KEY) {
        Import-Module -Name Microsoft.PowerShell.SecretManagement
        $apiKey = Get-Secret -Name 'Fossa-Bridge-NuGet-API-Key' -AsPlainText
    }
    else {
        $apiKey = $env:NUGET_API_KEY
    }

    Exec { dotnet nuget push $nugetPackagePath --source https://api.nuget.org/v3/index.json --api-key $apiKey }
}

# Synopsis: Publish NPM package
Task PublishNPM PackNPM, ValidateVersion, {
    $state = Import-Clixml -Path ".\.trash\$Instance\state.clixml"
    $npmPackagePath = $state.NPMPackagePath

    Exec { npm publish $npmPackagePath --access public --provenance }
}

# Synopsis: Publish
Task Publish PublishNuGet, PublishNPM
