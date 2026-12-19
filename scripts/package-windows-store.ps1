param(
 [Parameter(Mandatory=$true)][string]$IdentityName,
 [Parameter(Mandatory=$true)][string]$Publisher,
 [Parameter(Mandatory=$true)][string]$PublisherDisplayName,
 [Parameter(Mandatory=$true)][string]$Version,
 [string]$ReleaseDir='build/windows/x64/runner/Release',
 [string]$Output='build/store/SuffahHighSchool-x64.msix'
)
$ErrorActionPreference='Stop'
if($IdentityName -notmatch '^[A-Za-z0-9.-]{3,50}$' -or $Publisher -notmatch '^CN=' -or [string]::IsNullOrWhiteSpace($PublisherDisplayName)){throw 'Use the exact Partner Center product identity.'}
if($Version -notmatch '^\d+\.\d+\.\d+\.0$'){throw 'Store version must contain four components and end in .0'}
foreach($n in $Version.Split('.')){if([int]$n -gt 65535){throw 'Store version component exceeds 65535'}}
if(!(Test-Path "$ReleaseDir/suffah_high_school.exe")){throw 'Build Windows release first'}
$sdk=Join-Path ${env:ProgramFiles(x86)} 'Windows Kits/10/bin'
$tool=Get-ChildItem $sdk -Recurse -Filter makeappx.exe | Where-Object {$_.Directory.Name -eq 'x64'} | Sort-Object FullName -Descending | Select-Object -First 1
if(!$tool){throw 'Windows SDK MakeAppx not found'}
$stage=Join-Path ([System.IO.Path]::GetTempPath()) ('suffah-store-'+[guid]::NewGuid())
New-Item -ItemType Directory -Path $stage | Out-Null
try{
 Copy-Item "$ReleaseDir/*" $stage -Recurse -Force
 $assets=Join-Path $stage 'StoreAssets'
 New-Item -ItemType Directory -Path $assets | Out-Null
 Add-Type -AssemblyName System.Drawing
 $source=[System.Drawing.Image]::FromFile((Resolve-Path 'assets/icon/app_icon.png').Path)
 try{
  foreach($size in @(44,50,150,256,300)){
   $bitmap=[System.Drawing.Bitmap]::new($size,$size)
   $graphics=[System.Drawing.Graphics]::FromImage($bitmap)
   try{
    $graphics.Clear([System.Drawing.Color]::Transparent)
    $graphics.InterpolationMode=[System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $scale=[Math]::Min($size/$source.Width,$size/$source.Height)
    $w=[int]($source.Width*$scale);$h=[int]($source.Height*$scale)
    $graphics.DrawImage($source,[int](($size-$w)/2),[int](($size-$h)/2),$w,$h)
    $bitmap.Save((Join-Path $assets "Logo$size.png"),[System.Drawing.Imaging.ImageFormat]::Png)
   }finally{$graphics.Dispose();$bitmap.Dispose()}
  }
 }finally{$source.Dispose()}
 $name=[System.Security.SecurityElement]::Escape($IdentityName)
 $pub=[System.Security.SecurityElement]::Escape($Publisher)
 $display=[System.Security.SecurityElement]::Escape($PublisherDisplayName)
 $manifest=@"
<?xml version="1.0" encoding="utf-8"?>
<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10" xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10" xmlns:rescap="http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities" IgnorableNamespaces="uap rescap">
 <Identity Name="$name" Publisher="$pub" Version="$Version" ProcessorArchitecture="x64"/>
 <Properties><DisplayName>Suffah High School</DisplayName><PublisherDisplayName>$display</PublisherDisplayName><Logo>StoreAssets\Logo50.png</Logo></Properties>
 <Dependencies><TargetDeviceFamily Name="Windows.Desktop" MinVersion="10.0.17763.0" MaxVersionTested="10.0.26100.0"/></Dependencies>
 <Resources><Resource Language="en-us"/></Resources>
 <Applications><Application Id="SuffahHighSchool" Executable="suffah_high_school.exe" EntryPoint="Windows.FullTrustApplication"><uap:VisualElements DisplayName="Suffah High School" Description="School management and communication" BackgroundColor="transparent" Square150x150Logo="StoreAssets\Logo150.png" Square44x44Logo="StoreAssets\Logo44.png"/></Application></Applications>
 <Capabilities><Capability Name="internetClient"/><rescap:Capability Name="runFullTrust"/><DeviceCapability Name="microphone"/><DeviceCapability Name="webcam"/></Capabilities>
</Package>
"@
 [System.IO.File]::WriteAllText((Join-Path $stage 'AppxManifest.xml'),$manifest,[System.Text.UTF8Encoding]::new($false))
 $outputFull=[System.IO.Path]::GetFullPath($Output)
 New-Item -ItemType Directory -Force -Path ([System.IO.Path]::GetDirectoryName($outputFull)) | Out-Null
 & $tool.FullName pack /d $stage /p $outputFull /o
 if($LASTEXITCODE -ne 0 -or !(Test-Path $outputFull)){throw 'MSIX packaging failed'}
 # Validate the actual archive, not just the staging directory.
 $verify=Join-Path $stage 'verify-package'
 & $tool.FullName unpack /p $outputFull /d $verify /o
 if($LASTEXITCODE -ne 0){throw 'MSIX unpack verification failed'}
 [xml]$verifiedManifest=Get-Content (Join-Path $verify 'AppxManifest.xml') -Raw
 if($verifiedManifest.Package.Identity.Name -cne $IdentityName -or $verifiedManifest.Package.Identity.Publisher -cne $Publisher -or $verifiedManifest.Package.Properties.PublisherDisplayName -cne $PublisherDisplayName){throw 'MSIX identity verification failed'}
 foreach($size in @(44,50,150,256,300)){
  $file=Join-Path $verify "StoreAssets/Logo$size.png"
  $logo=[System.Drawing.Image]::FromFile($file)
  try{if($logo.Width -ne $size -or $logo.Height -ne $size){throw 'MSIX school logo dimensions mismatch'}}finally{$logo.Dispose()}
  if((Get-FileHash $file).Hash -ne (Get-FileHash (Join-Path $assets "Logo$size.png")).Hash){throw 'MSIX school logo differs from generated asset'}
 }
 Get-FileHash $outputFull -Algorithm SHA256
 Write-Host 'Store package created. Microsoft Store signs the package during distribution; this unsigned artifact is not a sideload installer.'
}finally{Remove-Item $stage -Recurse -Force}
