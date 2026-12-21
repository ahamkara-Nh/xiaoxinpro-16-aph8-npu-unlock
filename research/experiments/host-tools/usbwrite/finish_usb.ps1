# finish_usb.ps1 - after raw ISO write: create FAT32 partition in the free
# tail space of the stick and copy the experiment scripts there.
param([Parameter(Mandatory=$true)][int]$DiskNumber,
      [string]$SrcDir = "data\usbdata",
      [string]$RepoRoot = "C:\Users\user\.t3\projects\bios")

$ErrorActionPreference = 'Stop'

$disk = Get-Disk -Number $DiskNumber
if ($disk.BusType -ne 'USB') { throw "Disk $DiskNumber is not USB - abort ($($disk.FriendlyName))" }
Write-Output "target: $($disk.FriendlyName) $([math]::Round($disk.Size/1GB,1))GB"

Get-Partition -DiskNumber $DiskNumber | Format-Table PartitionNumber,Type,@{n='SizeMB';e={[math]::Round($_.Size/1MB)}},DriveLetter -AutoSize | Out-String | Write-Output

$part = New-Partition -DiskNumber $DiskNumber -UseMaximumSize
Start-Sleep -Seconds 2
$vol = Format-Volume -Partition $part -FileSystem FAT32 -NewFileSystemLabel "NPU-EXP" -Confirm:$false -Force | Out-Null
Start-Sleep -Seconds 2
$part = Get-Partition -DiskNumber $DiskNumber -PartitionNumber $part.PartitionNumber
if (-not $part.DriveLetter) {
    $free = @('E','F','G','H') | Where-Object { -not (Get-Volume -DriveLetter $_ -ErrorAction SilentlyContinue) } | Select-Object -First 1
    Set-Partition -DiskNumber $DiskNumber -PartitionNumber $part.PartitionNumber -NewDriveLetter $free
    $part = Get-Partition -DiskNumber $DiskNumber -PartitionNumber $part.PartitionNumber
}
$L = "$($part.DriveLetter):"
Write-Output "partition ready at $L"
Copy-Item -Recurse -Force "$RepoRoot\$SrcDir\*" "$L\"
Write-Output "files copied:"
Get-ChildItem -Recurse $L -Name | Out-String | Write-Output
Write-Output "FINISH-OK"
