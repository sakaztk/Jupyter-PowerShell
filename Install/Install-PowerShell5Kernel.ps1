#Requires -Version 5.1
<#
.SYNOPSIS
	Installs the Jupyter PowerShell 5 Kernel.

.PARAMETER WorkingFolder
	Temporary folder used for downloaded files. Defaults to the current directory.

.PARAMETER X64
	If specified, installs only the x64 variant.

.PARAMETER X86
	If specified, installs only the x86 (32-bit) variant.

.PARAMETER User
	Install into the current user's area only. No elevation is required.

.PARAMETER PythonPath
	Optional full path to the Python executable. If not specified, the script will attempt to locate it in the current environment.

.PARAMETER PackagePath
	Optional path to the Python package directory. If not specified, the script will attempt to determine it automatically.

.PARAMETER KernelPath
	Optional path to the Jupyter kernels directory. If not specified, the script will attempt to determine it automatically.

.PARAMETER Uninstall
	Remove the installed kernels. Both user-scope and system-scope locations
	are checked and cleaned.

.NOTES
	If neither -X64 nor -X86 is specified, both variants are installed.
	Without -User the script self-elevates to administrator.
#>
[CmdletBinding()]
param (
	[string]$WorkingFolder = '.',
	[string]$PythonPath,
	[string]$PackagePath,
	[string]$KernelPath,
	[switch]$X64,
	[switch]$X86,
	[switch]$User,
	[switch]$Uninstall,
	[string[]]$KernelFolder = ('powershell5','powershell5_x86'),
	[string[]]$PackageFolder = ('powershell5_kernel','powershell5_kernel_x86')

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
}

process {
	$WorkingFolder = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($WorkingFolder)
	$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
		[Security.Principal.WindowsBuiltInRole]::Administrator)

	if (-not $X64 -and -not $X86) {
		$X64 = $true
		$X86 = $true
	}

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
		if ($X64)      { $argList += '-X64' }
		if ($X86)      { $argList += '-X86' }
		if ($Uninstall) { $argList += '-Uninstall' }
		if ($WorkingFolder -ne '.') { $argList += "-WorkingFolder `"$WorkingFolder`"" }

		$scriptPath = $PSCommandPath
		if ([string]::IsNullOrEmpty($scriptPath)) {
			$scriptPath = Join-Path $env:TEMP 'Install-PowerShell5Kernel_elevated.ps1'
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
				foreach ($folder in $KernelFolder) {
					Remove-TargetDirectory -Path (Join-Path $kp $folder) -Label 'PowerShell 5 kernelspec'
				}
			}
			foreach ($pp in @($userPackagePath, $systemPackagePath)) {
				foreach ($folder in $PackageFolder) {
					Remove-TargetDirectory -Path (Join-Path $pp $folder) -Label 'PowerShell 5 package folder'
				}
			}
		}
		else {
			foreach ($folder in $KernelFolder) {
				Remove-TargetDirectory -Path (Join-Path $userKernelPath $folder) -Label 'PowerShell 5 kernelspec'
			}
			foreach ($folder in $PackageFolder) {
				Remove-TargetDirectory -Path (Join-Path $userPackagePath $folder) -Label 'PowerShell 5 package folder'
			}
		}
		Write-Host 'Uninstallation complete.'
		return
	}

	Write-Host "Fetching latest release information..."
	$releaseURI = 'https://github.com/sakaztk/Jupyter-PowerShell/releases'
	$releaseApi = 'https://api.github.com/repos/sakaztk/Jupyter-PowerShell/releases/latest'
	$latestRelease = Invoke-RestMethod -Uri $releaseApi -Headers @{ 'User-Agent' = 'Mozilla/5.0' }
	if (-not $latestRelease.tag_name) {
		throw "Could not determine latest release tag from $releaseApi"
	}
	$versionString = $latestRelease.tag_name
	$links = (Invoke-WebRequest -Uri "$releaseURI/expanded_assets/$versionString" -UseBasicParsing).Links.href

	$logoUri   = 'https://raw.githubusercontent.com/PowerShell/PowerShell/master/assets/Powershell_64.png'
	$logoCache = $null  # path to a downloaded copy; reused on second call

	if ($User) {
	$installPackagePath = $userPackagePath
	$installKernelPath  = $userKernelPath
	}
	else {
		$installPackagePath = $systemPackagePath
		$installKernelPath  = $systemKernelPath
	}
	Write-host 'Installing kernel...'
	$kernelTargets = @()
	if ($X64) {
		$kernelTargets += [pscustomobject]@{
		ZipName     = 'PowerShell5.zip'
		KernelName  = 'powershell5'
		DisplayName = 'PowerShell 5'
		InstallDir  = Join-Path $installPackagePath 'powershell5_kernel'
		}
	}

	if ($X86) {
		$kernelTargets += [pscustomobject]@{
			ZipName     = 'PowerShell5_x86.zip'
			KernelName  = 'powershell5_x86'
			DisplayName = 'PowerShell 5 (x86)'
			InstallDir  = Join-Path $installPackagePath 'powershell5_kernel_x86'
		}
	}

	foreach ($target in $kernelTargets) {
		$zipPath = Join-Path $WorkingFolder $target.ZipName
		$zipLink = $links | Select-String -Pattern ".*$([regex]::Escape($target.ZipName))$" | Select-Object -First 1
		if (-not $zipLink) {
			Write-Warning "$($target.ZipName) not found skipping..."
			continue
		}
		$fileUri = 'https://github.com' + $zipLink.ToString().Trim()

		Write-Host "Downloading $($target.ZipName) from $fileUri ..."

		try {
			Invoke-WebRequest -Uri $fileUri -UseBasicParsing -OutFile $zipPath
			$shaName = "$($target.ZipName).sha256"
			$shaLink = $links | Select-String -Pattern ".*$([regex]::Escape($shaName))$" | Select-Object -First 1
			if ($shaLink) {
				$shaUri = 'https://github.com' + $shaLink.ToString().Trim()
				$expectedHash = ((Invoke-WebRequest -Uri $shaUri -UseBasicParsing).Content -split '\s+')[0].Trim().ToLowerInvariant()
				$actualHash = (Get-FileHash -Path $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
				if ($actualHash -ne $expectedHash) {
					throw "SHA-256 validation failed. Expected $expectedHash but downloaded $actualHash."
				}
			}
			Write-Host "Extracting to $($target.InstallDir) ..."
			Expand-Archive -Path $zipPath -DestinationPath $target.InstallDir -Force
		}
		finally {
			if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
		}

		$kernelSpecDir = Join-Path $installKernelPath $target.KernelName
		New-Item -ItemType Directory -Path $kernelSpecDir -Force | Out-Null

		$logo64 = Join-Path $kernelSpecDir 'logo-64x64.png'
		$logo32 = Join-Path $kernelSpecDir 'logo-32x32.png'

		if ($null -ne $logoCache -and (Test-Path $logoCache)) {
			Copy-Item -Path $logoCache -Destination $logo64 -Force
		}
		else {
			Write-Host "Downloading kernel logo..."
			Invoke-WebRequest -Uri $logoUri -UseBasicParsing -OutFile $logo64
			$logoCache = $logo64
		}

		Add-Type -AssemblyName System.Drawing
		$image    = [System.Drawing.Image]::FromFile($logo64)
		$bitmap32 = New-Object System.Drawing.Bitmap(32, 32)
		$graphics = [System.Drawing.Graphics]::FromImage($bitmap32)
		try {
			$graphics.DrawImage($image, 0, 0, 32, 32)
			$bitmap32.Save($logo32, [System.Drawing.Imaging.ImageFormat]::Png)
		}
		finally {
			$graphics.Dispose()
			$bitmap32.Dispose()
			$image.Dispose()
		}

		$exePath = Join-Path $target.InstallDir 'Jupyter_PowerShell5.exe'
		$kernelJson = [ordered]@{
			argv         = @($exePath, '{connection_file}')
			display_name = $target.DisplayName
			language     = 'powershell'
		}
		[System.IO.File]::WriteAllText(
			(Join-Path $kernelSpecDir 'kernel.json'),
			($kernelJson | ConvertTo-Json -Depth 5),
			(New-Object System.Text.UTF8Encoding($false))
		)

		$extraPngs = Join-Path $target.InstallDir '*.png'
		if (Test-Path $extraPngs) {
			Move-Item -Path $extraPngs -Destination $kernelSpecDir -Force
		}

		Write-Host "$($target.DisplayName) kernel installed successfully."
	}
	Write-Host 'Installation complete.'
}
