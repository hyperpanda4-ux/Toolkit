# =================================================
# Toolkit
# Version 0.1.0
# Author: Gabby
#
# Description:
# Windows diagnostic and repair toolkit.
# =================================================

# =================================================
# Self-Elevation Check
# =================================================
# If not running as Administrator, relaunch this script elevated
# and exit the current (non-elevated) instance.

$CurrentIdentity = [Security.Principal.WindowsIdentity]::GetCurrent()
$CurrentPrincipal = [Security.Principal.WindowsPrincipal]::new($CurrentIdentity)
$IsAdmin = $CurrentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $IsAdmin)
{
    Write-Host "Administrator privileges required. A UAC prompt will appear so you can approve this." -ForegroundColor Yellow

    $ScriptPath = if ($PSCommandPath) { $PSCommandPath } else { $MyInvocation.MyCommand.Path }
    $CurrentExecutable = (Get-Process -Id $PID).Path

    if (-not $CurrentExecutable)
    {
        $CurrentExecutable = if (Get-Command pwsh.exe -ErrorAction SilentlyContinue) { "pwsh.exe" } else { "powershell.exe" }
    }

    try
    {
        Start-Process -FilePath $CurrentExecutable `
            -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$ScriptPath`"" `
            -Verb RunAs

        exit
    }
    catch
    {
        Write-Host ""
        Write-Host "Elevation was cancelled or failed. Toolkit cannot continue without administrator rights." -ForegroundColor Red
        Write-Host ""
        Read-Host "Press Enter to exit"
        exit
    }
}

Write-Host "============================================"
Write-Host "               Toolkit"
Write-Host "            Version 0.1.0"
Write-Host "============================================"
Write-Host ""

# =================================================
# Report Logging Setup
# =================================================

$Timestamp    = Get-Date -Format "yyyy-MM-dd_HH-mm-ss"
$ComputerName = $env:COMPUTERNAME
$ReportFolder = Join-Path -Path $PSScriptRoot -ChildPath "Reports"

if (-not (Test-Path $ReportFolder))
{
    New-Item -Path $ReportFolder -ItemType Directory | Out-Null
}

$ReportPath = Join-Path -Path $ReportFolder -ChildPath "ToolkitReport_${ComputerName}_${Timestamp}.txt"

try
{
    Start-Transcript -Path $ReportPath | Out-Null
    Write-Host "Logging full results to: $ReportPath"
}
catch
{
    Write-Host "Warning: Could not start logging. $_"
}

Write-Host ""

# Holds short one-line findings for the summary printed at the end of the run
$Summary = @()

# =================================================
# Hardware Information
# =================================================

Write-Host "Hardware Information"
Write-Host "============================================"
Write-Host ""

$System = Get-CimInstance Win32_ComputerSystem
$BIOS = Get-CimInstance Win32_BIOS

$Manufacturer = $System.Manufacturer
$Model = $System.Model
$SerialNumber = $BIOS.SerialNumber


Write-Host "Manufacturer: $Manufacturer"
Write-Host "Model:        $Model"
Write-Host "Serial:       $SerialNumber"

Write-Host ""

$CPU = Get-CimInstance Win32_Processor
$CPUName = $CPU.Name

Write-Host "CPU: $CPUName"

$RAM = Get-CimInstance Win32_PhysicalMemory

$RAMSpeed = ($RAM.Speed | Select-Object -First 1)
$RAMTotal = [math]::Round($System.TotalPhysicalMemory / 1GB, 0)

Write-Host "Memory:        $RAMTotal GB @ $RAMSpeed MHz"

$GPU = Get-CimInstance Win32_VideoController
$GPUName = $GPU.Name
Write-Host "Graphics:      $GPUName"
Write-Host ""

$Drives = Get-PhysicalDisk

foreach ($Drive in $Drives)
{
    $DriveSize = [math]::Round($Drive.Size / 1GB, 0)

    Write-Host "Drive:     $($Drive.FriendlyName)"
    Write-Host "Type:      $($Drive.MediaType)"
    Write-Host "Capacity:  $DriveSize GB"

    Write-Host ""
}

# =============================================
# Operating System
# =============================================

$OS = Get-CimInstance Win32_OperatingSystem
$OSName = $OS.Caption
$OSVersion = $OS.Version 

Write-Host "Operating System: $OSName"
Write-Host "Version:          $OSVersion"

Write-Host ""

# =============================================
# System Diagnostics
# =============================================

Write-Host "System Diagnostics"
Write-Host "============================================"
Write-Host ""

# ------------------------------------------------
# Drive Health
# ------------------------------------------------

Write-Host "Drive Health"

foreach ($Drive in $Drives)
{
    Write-Host "Drive:     $($Drive.FriendlyName)"
    Write-Host "Status:    $($Drive.HealthStatus)"
    Write-Host ""

    if ($Drive.HealthStatus -ne "Healthy")
    {
        $Summary += "[ATTENTION] Drive '$($Drive.FriendlyName)' health status: $($Drive.HealthStatus)"
        Write-Host "Drive health warning detected." -ForegroundColor Red
    }
}

# ------------------------------------------------
# Device Manager
# ------------------------------------------------

Write-Host "Device Manager"
Write-Host "============================================"

$Devices = Get-CimInstance Win32_PnPEntity
$ProblemDevices = $Devices | Where-Object { $_.ConfigManagerErrorCode -ne 0 }

if ($ProblemDevices.Count -eq 0)
{
    Write-Host "No device errors detected."
}
else
{
	$Summary += "[ATTENTION] $($ProblemDevices.Count) device(s) with errors in Device Manager"
	Write-Host "Device manager issues detected." -ForegroundColor Red

	foreach ($Device in $ProblemDevices)
	{
    		switch ($Device.ConfigManagerErrorCode)
    		{
        		10 { $Description = "This device cannot start." }
        		22 { $Description = "This device is disabled." }
        		28 { $Description = "The driver is not installed." }
        		31 { $Description = "Windows cannot load the drivers." }
        		43 { $Description = "Windows has stopped this device." }
        		45 { $Description = "The device is not connected." }

        		Default
        		{
            			$Description = "Unknown error code ($($Device.ConfigManagerErrorCode))."
     	   		}
   		 }

    		Write-Host "Device:       $($Device.Name)"
    		Write-Host "Error Code:   $($Device.ConfigManagerErrorCode)"
    		Write-Host "Description:  $Description"
   		Write-Host ""
	}
}
Write-Host ""

# =======================================
# Windows Update status
# =======================================

Write-Host "Windows Update"
Write-Host "============================================"

$UpdateSession = New-Object -ComObject Microsoft.Update.Session

$UpdateSearcher = $UpdateSession.CreateUpdateSearcher()

Write-Host "Searching for available updates..."

$SearchResult = $UpdateSearcher.Search("IsInstalled=0")

Write-Host "Update search complete."
Write-Host ""

$UpdateCount = $SearchResult.Updates.Count
$UpdateStatus = "Up to date"

if ($UpdateCount -eq 0)
{
    Write-Host "Status:            Up to date"
}
else
{
    $UpdateStatus = "Updates available ($UpdateCount)"
    Write-Host "Status:            Updates Available"
    Write-Host "Updates Found:     $UpdateCount"
    $Summary += "[ATTENTION] $UpdateCount Windows update(s) available"
    Write-Host "Updates are available." -ForegroundColor Red
}
Write-Host ""

# ===============================================
# Microsoft Defender Scan
# ===============================================

Write-Host "Microsoft Defender Scan"
Write-Host "============================================"

$DefenderPath = Join-Path -Path $env:ProgramFiles -ChildPath "Windows Defender\MpCmdRun.exe"
$DefenderStatus = "Skipped"

if (Test-Path $DefenderPath)
{
    Write-Host "Running Microsoft Defender quick scan..."
    Write-Host ""

    & $DefenderPath -Scan -ScanType 1

    if ($LASTEXITCODE -eq 0)
    {
        $DefenderStatus = "Completed successfully"
        Write-Host "Defender quick scan completed successfully."
        $Summary += "[OK] Microsoft Defender quick scan completed successfully"
    }
    else
    {
        $DefenderStatus = "Completed with warnings or errors (exit code $LASTEXITCODE)"
        Write-Host "Defender quick scan completed with warnings or errors."
        Write-Host "Exit Code: $LASTEXITCODE"
        $Summary += "[ATTENTION] Microsoft Defender quick scan exited with code $LASTEXITCODE"
    Write-Host "Microsoft Defender reported a problem." -ForegroundColor Red
    }
}
else
{
    $DefenderStatus = "Skipped - Defender executable not found"
    Write-Host "Microsoft Defender executable not found. Scan skipped."
    $Summary += "[INFO] Microsoft Defender scan skipped because MpCmdRun.exe was not found"
}

Write-Host ""

# ===============================================
# Starting Automatic Repairs...
# ===============================================

Write-Host "==============================================="
Write-Host "Starting Automatic Repairs..."
Write-Host "==============================================="		
Write-Host ""

Write-Host "Running DISM RestoreHealth..."
Write-Host ""

$DismStatus = "Completed with errors"
DISM /Online /Cleanup-Image /RestoreHealth

if ($LASTEXITCODE -eq 0)
{
    $DismStatus = "Completed successfully"
    Write-Host ""
    Write-Host "DISM completed successfully."
    $Summary += "[OK] DISM RestoreHealth completed successfully"
}
else
{
    Write-Host ""
    Write-Host "DISM completed with errors."
    Write-Host "Exit Code: $LASTEXITCODE"
    $Summary += "[ATTENTION] DISM RestoreHealth exited with code $LASTEXITCODE"
    Write-Host "DISM reported a problem." -ForegroundColor Red
}

Write-Host ""

Write-Host "Running System File Checker..."
Write-Host ""

$SfcStatus = "Completed with warnings or errors"
sfc /scannow

if ($LASTEXITCODE -eq 0)
{
    $SfcStatus = "Completed successfully"
    Write-Host ""
    Write-Host "SFC completed successfully."
    $Summary += "[OK] System File Checker completed successfully"
}
else
{
    Write-Host ""
    Write-Host "SFC completed with warnings or errors."
    Write-Host "Exit Code: $LASTEXITCODE"
    $Summary += "[ATTENTION] SFC exited with code $LASTEXITCODE - review CBS.log"
    Write-Host "SFC reported a problem." -ForegroundColor Red
}

Write-Host ""

# ------------------------------------------------
# Check Disk
# ------------------------------------------------

Write-Host "Check Disk"
Write-Host "============================================"
Write-Host ""

$RunCHKDSK = (Read-Host "Run Check Disk on drive C:? (Y/N)").ToUpper()

Write-Host ""

$ChkDskStatus = "Skipped by user"

if ($RunCHKDSK -eq "Y")
{
    Write-Host "Running Check Disk..."
    Write-Host ""

    chkdsk C: /F

    Write-Host ""
    Write-Host "CHKDSK completed."
    $ChkDskStatus = "Completed"
    $Summary += "[INFO] CHKDSK was run on C: (a restart may be required to finish repairs)"
}
else
{
    Write-Host "CHKDSK skipped."
    $Summary += "[INFO] CHKDSK was skipped by user"
}

Write-Host ""

# =================================================
# Summary
# =================================================

Write-Host "============================================"
Write-Host "               Summary"
Write-Host "============================================"
Write-Host ""

if ($Summary.Count -eq 0)
{
    Write-Host "No issues found."
}
else
{
    foreach ($Line in $Summary)
    {
        if ($Line -like "[ATTENTION]*")
        {
            Write-Host $Line -ForegroundColor Red
        }
        else
        {
            Write-Host $Line
        }
    }
}

Write-Host ""
Write-Host "============================================"
Write-Host ""

try
{
    Stop-Transcript | Out-Null
}
catch
{
    # No transcript was running
}

if (Test-Path $ReportPath)
{
    $ReportLines = [System.Collections.Generic.List[string]]::new()

    $ReportLines.Add("Windows Diagnostic and Repair Report")
    $ReportLines.Add("============================================")
    $ReportLines.Add("Computer: $ComputerName")
    $ReportLines.Add("Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
    $ReportLines.Add("")
    $ReportLines.Add("System Information")
    $ReportLines.Add("--------------------------------------------")
    $ReportLines.Add("Operating System: $OSName")
    $ReportLines.Add("Version: $OSVersion")
    $ReportLines.Add("Manufacturer: $Manufacturer")
    $ReportLines.Add("Model: $Model")
    $ReportLines.Add("Serial Number: $SerialNumber")
    $ReportLines.Add("CPU: $CPUName")
    $ReportLines.Add("Memory: $RAMTotal GB @ $RAMSpeed MHz")
    $ReportLines.Add("Graphics: $GPUName")
    $ReportLines.Add("")
    $ReportLines.Add("Scan Results")
    $ReportLines.Add("--------------------------------------------")
    $ReportLines.Add("Windows Update: $UpdateStatus")
    $ReportLines.Add("Microsoft Defender: $DefenderStatus")
    $ReportLines.Add("DISM RestoreHealth: $DismStatus")
    $ReportLines.Add("System File Checker: $SfcStatus")
    $ReportLines.Add("Check Disk: $ChkDskStatus")
    $ReportLines.Add("")
    $ReportLines.Add("Summary")
    $ReportLines.Add("--------------------------------------------")

    if ($Summary.Count -eq 0)
    {
        $ReportLines.Add("No issues found.")
    }
    else
    {
        foreach ($Line in $Summary)
        {
            $ReportLines.Add($Line)
        }
    }

    $ReportLines.Add("")
    $ReportLines.Add("Recommended Next Steps")
    $ReportLines.Add("--------------------------------------------")
    $ReportLines.Add("- If updates are still pending, allow them to install and restart the device.")
    $ReportLines.Add("- If system files were repaired, reboot the computer to complete the process.")
    $ReportLines.Add("- If problems continue, review the Windows logs or run the toolkit again after restarting.")
    $ReportLines.Add("")
    $ReportLines.Add("ASCII Frog")
    $ReportLines.Add("--------------------------------------------")
    $ReportLines.Add("   /\_/")
    $ReportLines.Add("  ( o.o )")
    $ReportLines.Add("   > ^ <")

    Set-Content -Path $ReportPath -Value $ReportLines
    Write-Host "Full report saved to: $ReportPath"
    Write-Host ""
    Read-Host "Toolkit has finished. Press Enter to exit"
    return
}




 