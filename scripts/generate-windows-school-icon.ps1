param(
 [string]$Source='assets/icon/app_icon.png',
 [string]$Output='windows/runner/resources/app_icon.ico'
)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Drawing
$sourceImage=[System.Drawing.Image]::FromFile((Resolve-Path $Source).Path)
$sizes=@(16,24,32,48,64,128,256)
$images=[System.Collections.Generic.List[byte[]]]::new()
try {
 foreach($size in $sizes){
  $bitmap=[System.Drawing.Bitmap]::new($size,$size,[System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $graphics=[System.Drawing.Graphics]::FromImage($bitmap)
  $memory=[System.IO.MemoryStream]::new()
  try{
   $graphics.Clear([System.Drawing.Color]::Transparent)
   $graphics.InterpolationMode=[System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
   $graphics.PixelOffsetMode=[System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
   $scale=[Math]::Min($size/$sourceImage.Width,$size/$sourceImage.Height)
   $w=[Math]::Max(1,[int]($sourceImage.Width*$scale))
   $h=[Math]::Max(1,[int]($sourceImage.Height*$scale))
   $graphics.DrawImage($sourceImage,[int](($size-$w)/2),[int](($size-$h)/2),$w,$h)
   $bitmap.Save($memory,[System.Drawing.Imaging.ImageFormat]::Png)
   $images.Add($memory.ToArray())
  }finally{$memory.Dispose();$graphics.Dispose();$bitmap.Dispose()}
 }
}finally{$sourceImage.Dispose()}
# ICO directory with a PNG payload per resolution (supported on Windows 10/11).
$full=[System.IO.Path]::GetFullPath($Output)
New-Item -ItemType Directory -Path ([System.IO.Path]::GetDirectoryName($full)) -Force | Out-Null
$stream=[System.IO.File]::Create($full)
$writer=[System.IO.BinaryWriter]::new($stream)
try{
 $writer.Write([uint16]0);$writer.Write([uint16]1);$writer.Write([uint16]$sizes.Count)
 $offset=6+16*$sizes.Count
 for($i=0;$i -lt $sizes.Count;$i++){
  $side=[byte]($sizes[$i] % 256)
  $writer.Write($side);$writer.Write($side)
  $writer.Write([byte]0);$writer.Write([byte]0)
  $writer.Write([uint16]1);$writer.Write([uint16]32)
  $writer.Write([uint32]$images[$i].Length);$writer.Write([uint32]$offset)
  $offset+=$images[$i].Length
 }
 foreach($png in $images){$writer.Write([byte[]]$png)}
}finally{$writer.Dispose()}
# System.Drawing.Icon may choose a smaller frame based on display metrics.
# Validate the actual ICO directory and decode every embedded PNG instead.
$bytes=[System.IO.File]::ReadAllBytes($full)
$inputStream=[System.IO.MemoryStream]::new($bytes)
$reader=[System.IO.BinaryReader]::new($inputStream)
try {
 if($reader.ReadUInt16() -ne 0 -or $reader.ReadUInt16() -ne 1 -or $reader.ReadUInt16() -ne $sizes.Count){throw 'Invalid ICO header'}
 $expectedOffset=6+16*$sizes.Count
 foreach($size in $sizes){
  $width=[int]$reader.ReadByte(); $height=[int]$reader.ReadByte()
  if($width -eq 0){$width=256}; if($height -eq 0){$height=256}
  $colors=$reader.ReadByte(); $reserved=$reader.ReadByte()
  $planes=$reader.ReadUInt16(); $depth=$reader.ReadUInt16()
  $length=$reader.ReadUInt32(); $start=$reader.ReadUInt32()
  if($width -ne $size -or $height -ne $size -or $reserved -ne 0 -or $planes -ne 1 -or $depth -ne 32 -or $length -lt 8 -or $start -ne $expectedOffset -or ([long]$start+$length) -gt $bytes.Length){throw "Invalid ICO directory entry for ${size}px"}
  $frame=[System.IO.MemoryStream]::new($bytes,[int]$start,[int]$length,$false)
  try {
   $decoded=[System.Drawing.Image]::FromStream($frame,$false,$true)
   try {
    if($decoded.Width -ne $size -or $decoded.Height -ne $size -or $decoded.RawFormat.Guid -ne [System.Drawing.Imaging.ImageFormat]::Png.Guid){throw "Invalid PNG frame for ${size}px"}
   }finally{$decoded.Dispose()}
  }finally{$frame.Dispose()}
  $expectedOffset+=$length
 }
 if($expectedOffset -ne $bytes.Length){throw 'Unexpected ICO trailing data'}
}finally{$reader.Dispose()}
# Also ensure Windows can load the icon at its preferred display size.
$icon=[System.Drawing.Icon]::new($full)
$icon.Dispose()
Write-Host "School crest generated at all seven Windows icon resolutions."
Get-FileHash $full -Algorithm SHA256
