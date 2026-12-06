#Requires -Version 5.1
<#
.SYNOPSIS
	Installs the Jupyter PowerShell SDK Kernel (requires .NET 11).

.DESCRIPTION
	Checks whether .NET 11 Runtime or SDK is already installed.
	If neither is found, installs the Runtime automatically.
	winget is used if available; otherwise falls back to web download.

.PARAMETER WorkingFolder
	Temporary folder used for downloaded files. Defaults to the current directory.

.PARAMETER User
	Install into the current user's area only. No elevation is required.
	NOTE: .NET 11 Runtime installation is skipped in user mode (requires admin).

.PARAMETER PythonPath
	Optional full path to the Python executable. If not specified, the script will attempt to locate it in the current environment.

.PARAMETER PackagePath
	Optional path to the Python package directory. If not specified, the script will attempt to determine it automatically.

.PARAMETER KernelPath
	Optional path to the Jupyter kernels directory. If not specified, the script will attempt to determine it automatically.

.PARAMETER Uninstall
	Remove the installed kernel. Both user-scope and system-scope locations
	are checked and cleaned.
#>
[CmdletBinding()]
param (
	[string]$WorkingFolder = '.',
	[switch]$User,
	[string]$PythonPath,
	[string]$PackagePath,
	[string]$KernelPath,
	[switch]$Uninstall,
	[string]$KernelFolder = 'powershellSDK',
	[string]$PackageFolder = 'powershellSDK_kernel'
)

begin {
	$ErrorActionPreference = 'Stop'
	$ProgressPreference    = 'SilentlyContinue'

	function Remove-TargetDirectory {
		param (
			[string]$Path,
			[string]$Label
		)

		if (Test-Path $Path) {
			try {
				Remove-Item -Path $Path -Recurse -Force
				Write-Host "Removed ${Label}: $Path"
			}
			catch {
				Write-Warning "Could not remove ${Label} at $Path : $_"
			}
		}
		else {
			Write-Host "$Label not found: $Path"
		}
	}

	function Test-WingetAvailable {
		try {
			$null = & winget --version 2>$null
			return $true
		}
		catch { return $false }
	}

	function Test-DotNet11Installed {
		try {
			$runtimes = & dotnet --list-runtimes 2>$null
			if ($runtimes -match 'Microsoft\.NETCore\.App 11\.') { return $true }
			$sdks = & dotnet --list-sdks 2>$null
			if ($sdks -match '^11\.') { return $true }
		}
		catch { }

		$regPaths = @(
			'HKLM:\SOFTWARE\dotnet\Setup\InstalledVersions\x64\sharedfx\Microsoft.NETCore.App',
			'HKLM:\SOFTWARE\dotnet\Setup\InstalledVersions\x64\sdk',
			'HKLM:\SOFTWARE\WOW6432Node\dotnet\Setup\InstalledVersions\x64\sharedfx\Microsoft.NETCore.App'
		)
		foreach ($path in $regPaths) {
			if (Test-Path $path) {
				$versions = Get-Item $path | Select-Object -ExpandProperty Property -ErrorAction SilentlyContinue
				if ($versions -match '^11\.') { return $true }
			}
		}
		return $false
	}

	function Install-DotNet11RuntimeByWinget {
		$package = 'Microsoft.DotNet.Runtime.11'
		$result  = winget list $package 2>$null
		if ($result -match [regex]::Escape($package)) {
			Write-Host "Upgrading $package ..."
			winget upgrade $package --accept-package-agreements --accept-source-agreements
		}
		else {
			Write-Host "Installing $package ..."
			winget install $package --accept-package-agreements --accept-source-agreements
		}
	}

	function Install-DotNet11RuntimeByWeb {
		param (
			[string]$TempFolder
		)

		Write-Host "Looking up latest .NET 11 Runtime installer..."
		$links     = (Invoke-WebRequest -Uri 'https://dotnet.microsoft.com/en-us/download/dotnet/11.0/runtime' -UseBasicParsing).Links.href
		$latestVer = ($links |
			Select-String -Pattern '.*runtime.*windows-x64-installer' |
			ForEach-Object { [version](($_ -replace '.*runtime-(([0-9]+\.){1}[0-9]+(\.[0-9]+)?)-.*', '$1')) } |
			Sort-Object -Descending |
			Select-Object -First 1
			).ToString()
		$latestUri = 'https://dotnet.microsoft.com' + ($links | Select-String -Pattern ".*runtime-$([regex]::Escape($latestVer))-windows-x64-installer" | Select-Object -First 1).ToString().Trim()
		$fileUri   = ((Invoke-WebRequest -Uri $latestUri -UseBasicParsing).Links.href | Select-String -Pattern '.*\.exe' | Select-Object -First 1).ToString().Trim()

		$dotnetInstaller = Join-Path $TempFolder 'dotnet.exe'
		Write-Host "Downloading .NET Runtime installer from $fileUri ..."
		Invoke-WebRequest -Uri $fileUri -UseBasicParsing -OutFile $dotnetInstaller
		Write-Host "Running .NET Runtime installer..."
		Start-Process -FilePath $dotnetInstaller -ArgumentList '/install /passive /norestart' -Wait
		Remove-Item $dotnetInstaller -Force -Verbose
	}

}

process {

	$WorkingFolder = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($WorkingFolder)
	$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
		[Security.Principal.WindowsBuiltInRole]::Administrator)

	Write-Host 'Determine Python path'
	if ($PythonPath) {
		if (-not (Test-Path $PythonPath)) {
			throw "Python executable not found at $PythonPath"
		}
	}
	else {
		$PythonPath = (Get-Command python -ErrorAction SilentlyContinue).Source
		if (-not $PythonPath) {
			throw 'Python/Jupyter is required. Install Jupyter, or activate an environment containing python.'
		}
	}
	Write-Host "PythonPath = $PythonPath"

	Write-Host 'Determine user package path'
	if ($PackagePath) {
		$userPackagePath = $PackagePath
	}
	else {
		try{
			$userPackagePath = & $PythonPath -c 'import site; print(site.getusersitepackages())'
		}
		catch {
			throw 'Could not determine user package path. Please specify -PackagePath.'
		}
	}
	if (-not (Test-Path $userPackagePath)) {
		New-Item -ItemType Directory -Path $userPackagePath -Force | Out-Null
	}
	Write-Host "PackagePath(User) = $userPackagePath"

	Write-Host 'Determine user kernel path'
	if ($KernelPath) {
		$userKernelPath = $KernelPath
	}
	else {
		try {
			$userKernelPath = Join-Path (& $PythonPath -m jupyter --data-dir) 'kernels'
		}
		catch {
			throw 'Could not determine user kernel path. Please specify -KernelPath.'
		}
	}
	if (-not (Test-Path $userKernelPath)) {
		New-Item -ItemType Directory -Path $userKernelPath -Force | Out-Null
	}
	Write-Host "KernelPath(User) = $userKernelPath"

	Write-Host 'Determine system package path'
	if ($PackagePath) {
		$systemPackagePath = $PackagePath
		}
	else {
		try {
			$systemPackagePath = & $PythonPath -c 'import site; print(site.getsitepackages()[0])'
		}
		catch {
			throw "Could not determine system package path. Please specify -PackagePath or run as administrator."
		}
	}
	if (-not (Test-Path $systemPackagePath)) {
		throw "System package path not found at $systemPackagePath."
	}
	Write-Host "PackagePath(System) = $systemPackagePath"

	Write-Host 'Determine system kernel path'
	if ($KernelPath) {
		$systemKernelPath = $KernelPath
	}
	else {
		try {
			$systemKernelPath = Join-Path (& $PythonPath -c 'import jupyter_core.paths as p; print(p.SYSTEM_JUPYTER_PATH[0])') 'kernels'
		}
		catch {
			throw "Could not determine system kernel path. Please specify -KernelPath or run as administrator."
		}
	}
	if (-not (Test-Path $systemKernelPath)) {
		throw "System kernel path not found at $systemKernelPath."
	}
	Write-Host "KernelPath(System) = $systemKernelPath"

	if (-not $User -and -not $isAdmin) {
		Write-Host 'Administrator privileges required. Re-launching as administrator...'

		$argList = @()
		if ($Uninstall) { $argList += '-Uninstall' }
		if ($WorkingFolder -ne '.') { $argList += "-WorkingFolder `"$WorkingFolder`"" }
		if (-not [string]::IsNullOrWhiteSpace($ExecutablePath)) { $argList += "-ExecutablePath `"$ExecutablePath`"" }

		$scriptPath = $PSCommandPath
		if ([string]::IsNullOrEmpty($scriptPath)) {
			$scriptPath = Join-Path $env:TEMP 'Install-PowerShell7Kernel_elevated.ps1'
			$MyInvocation.MyCommand.Definition | Set-Content -Path $scriptPath -Encoding UTF8
		}

		$psExe = (Get-Process -Id $PID).Path
		$argFull = "-NoExit -NoProfile -ExecutionPolicy Bypass -File `"$scriptPath`" $($argList -join ' ') -PythonPath `"$PythonPath`" -PackagePath `"$systemPackagePath`" -KernelPath `"$systemKernelPath`""

		Start-Process -FilePath $psExe -ArgumentList $argFull -Verb RunAs -Wait
		exit
	}


	if (-not (Test-Path $WorkingFolder)) {
		Write-Host "Creating working folder at $WorkingFolder ..."
		New-Item -ItemType Directory -Path $WorkingFolder -Force -Verbose
	}

	if ($Uninstall) {
		Write-Host 'Uninstall mode selected. Checking both user and system locations...'
		if (-not $User) {
			foreach ($kp in @($userKernelPath, $systemKernelPath)) {
				Remove-TargetDirectory -Path (Join-Path $kp $KernelFolder) -Label 'PowerShell SDK kernelspec'
			}
			foreach ($pp in @($userPackagePath, $systemPackagePath)) {
				Remove-TargetDirectory -Path (Join-Path $pp $PackageFolder) -Label 'PowerShell SDK package folder'
			}
		}
		else {
			Remove-TargetDirectory -Path (Join-Path $userKernelPath $KernelFolder) -Label 'PowerShell SDK kernelspec'
			Remove-TargetDirectory -Path (Join-Path $userPackagePath $PackageFolder) -Label 'PowerShell SDK package folder'
		}
		Write-Host 'Uninstallation complete.'
		return
	}

	Write-Host "Checking .NET 11 installation status..."
	if (Test-DotNet11Installed) {
		Write-Host ".NET 11 Runtime or SDK is already installed. Skipping .NET installation."
	}
	else {
		Write-Host ".NET 11 not found. Installing Runtime..."
		try {
			if (Test-WingetAvailable) {
				Write-Host "winget is available. Using winget..."
				Install-DotNet11RuntimeByWinget
			}
			else {
				Write-Host "winget is not available. Falling back to web download..."
				Install-DotNet11RuntimeByWeb -TempFolder $WorkingFolder
			}
		}
		catch {
			Write-Warning "Error installing .NET 11 Runtime: $_"
		}
	}

	Write-Host "Fetching latest release information..."
	$releaseApi    = 'https://api.github.com/repos/sakaztk/Jupyter-PowerShellSDK/releases/latest'
	$latestRelease = Invoke-RestMethod -Uri $releaseApi -Headers @{ 'User-Agent' = 'Mozilla/5.0' }
	if (-not $latestRelease.tag_name) {
		throw "Could not determine latest release tag from $releaseApi"
	}
	Write-Host "Latest release: $($latestRelease.tag_name)"

	Write-Host 'Downloading PowerShell SDK kernel package...'
	$zipName = 'PowerShellSDK.zip'
	$zipPath = Join-Path $WorkingFolder $zipName
	$versionString = $latestRelease.tag_name
	$releaseURI    = 'https://github.com/sakaztk/Jupyter-PowerShellSDK/releases'
	$links         = (Invoke-WebRequest -Uri "$releaseURI/expanded_assets/$versionString" -UseBasicParsing).Links.href
	$fileLink      = $links | Select-String -Pattern 'Jupyter-PowerShellSDK.*\.zip|PowerShellSDK\.zip' | Select-Object -First 1
	if (-not $fileLink) {
		throw "Could not locate PowerShellSDK zip asset in release assets for $versionString"
	}
	$fileUri = 'https://github.com' + $fileLink.ToString().Trim()

	if ($User) {
		$packagePath = $userPackagePath
		$kernelPath  = $userKernelPath
	}
	else {
		$packagePath = $systemPackagePath
		$kernelPath  = $systemKernelPath
	}

	$installDir = Join-Path $packagePath $PackageFolder

	try {
		Write-Host "Downloading $zipName from $fileUri ..."
		Invoke-WebRequest -Uri $fileUri -UseBasicParsing -OutFile $zipPath
		$shaLink = $links | Select-String -Pattern 'PowerShellSDK\.zip\.sha256|PowerShellSDK\.sha256' | Select-Object -First 1
		if ($shaLink) {
			$shaUri = 'https://github.com' + $shaLink.ToString().Trim()
			$expectedHash = ((Invoke-WebRequest -Uri $shaUri -UseBasicParsing).Content -split '\s+')[0].Trim().ToLowerInvariant()
			$actualHash = (Get-FileHash -Path $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
			if ($actualHash -ne $expectedHash) {
				throw "SHA-256 validation failed. Expected $expectedHash but downloaded $actualHash."
			}
		}
		Write-Host "Extracting to $installDir ..."
		Expand-Archive -Path $zipPath -DestinationPath $installDir -Force
	}
	finally {
		if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
	}

	$kernelSpecDir = Join-Path $kernelPath $KernelFolder
	New-Item -ItemType Directory -Path $kernelSpecDir -Force | Out-Null

	$logo64 = Join-Path $kernelSpecDir 'logo-64x64.png'
	$logo32 = Join-Path $kernelSpecDir 'logo-32x32.png'
	Write-Host "Downloading kernel logo..."
	Invoke-WebRequest -UseBasicParsing `
		-Uri 'https://raw.githubusercontent.com/PowerShell/PowerShell/master/assets/Powershell_black_64.png' `
		-OutFile $logo64

	Add-Type -AssemblyName System.Drawing
	$image    = [System.Drawing.Image]::FromFile($logo64)
	$bitmap32 = New-Object System.Drawing.Bitmap(32, 32)
	$graphics = [System.Drawing.Graphics]::FromImage($bitmap32)
	$graphics.DrawImage($image, 0, 0, 32, 32)
	$bitmap32.Save($logo32, [System.Drawing.Imaging.ImageFormat]::Png)
	$graphics.Dispose()
	$bitmap32.Dispose()
	$image.Dispose()

	# Write kernel.json
	$exePath = Join-Path $installDir 'Jupyter_PowerShellSDK.exe'
	$kernelJson = [ordered]@{
		argv = @($exePath, '{connection_file}')
		display_name = 'PowerShell SDK'
		language = 'powershell'
	}
	[System.IO.File]::WriteAllText((Join-Path $kernelSpecDir 'kernel.json'), ($kernelJson | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))

	# Move any extra PNGs shipped with the archive
	$extraPngs = Join-Path $installDir '*.png'
	if (Test-Path $extraPngs) {
		Move-Item -Path $extraPngs -Destination $kernelSpecDir -Force
	}

	Write-Host "Installation complete."
}
