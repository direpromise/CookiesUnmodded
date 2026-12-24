# Run with pwsh from any directory. Only the CookiesClient subfolder is packaged.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$source = Join-Path $root 'CookiesClient'
$manifest = Get-Content -LiteralPath "$source/manifest.json" -Raw | ConvertFrom-Json
$name = $manifest.name
$version = $manifest.version_number
if ($name -cne 'CookiesClient' -or $version -cnotmatch '^\d+\.\d+\.\d+$') { throw 'Invalid CookiesClient manifest.' }
if (!$manifest.description -or $manifest.description.Length -gt 250) { throw 'Invalid Thunderstore description.' }
$changes = Get-Content -LiteralPath "$source/CHANGELOG.md" -TotalCount 1
if ($changes -cne "# $name $version") { throw "Add the $version changelog before packaging." }
$entries = [ordered]@{}
foreach ($file in 'manifest.json', 'README.md', 'CHANGELOG.md', 'icon.png', 'LICENSE') {
    $entries[$file] = "$source/$file"
}
$icon = [IO.File]::ReadAllBytes($entries['icon.png'])
if ([BitConverter]::ToString($icon, 0, 8) -ne '89-50-4E-47-0D-0A-1A-0A' -or
    [BitConverter]::ToString($icon, 16, 8) -ne '00-00-01-00-00-00-01-00') { throw 'Expected a 256x256 PNG.' }

$packages = @{}
foreach ($dependency in $manifest.dependencies) {
    if ($dependency -cnotmatch '^([a-zA-Z0-9_]+-[a-zA-Z0-9_]+)-(\d+\.\d+\.\d+)$') { throw "Invalid dependency $dependency" }
    $id = $Matches[1]
    if ($packages.ContainsKey($id) -or $id -in 'ChocolateCookies-CookiesClient', 'ChocolateCookies-CookiesServer', 'mr_hat-NicheTweaks') {
        throw "Duplicate or unexpected dependency $id"
    }
    $packages[$id] = $Matches[2]
}
# Ship only reviewed overrides. Never include a whole profile, cache, DLL or keybind file.
$configs = [ordered]@{
    'ainavt.lc.lethalconfig.cfg' = 'AinaVT-LethalConfig'
    'DiggC.CruiserImproved.cfg' = 'DiggC-CruiserImproved'
    'mattymatty.MattyFixes.cfg' = 'mattymatty-Matty_Fixes'
    'ScienceBird.ScienceBirdTweaks.cfg' = 'ScienceBird-ScienceBird_Tweaks'
    'TerminalFormatter.cfg' = 'mrov-TerminalFormatter'
    'uk.1a3.lethalfixes.cfg' = 'Dev1A3-LethalFixes'
}
foreach ($id in (@($configs.Values) + 'BepInEx-BepInExPack', 'ChocolateCookies-CookiesScraps',
        'ChocolateCookies-CookiesSounds', 'ChocolateCookies-CookiesPresents')) {
    if (!$packages.ContainsKey($id)) { throw "Missing dependency $id" }
}
foreach ($file in $configs.Keys) {
    $path = "BepInEx/config/$file"
    $entries[$path] = "$source/$path"
    if ((Get-Item -LiteralPath "$source/$path").Length -eq 0) { throw "Empty config $file" }
}
$science = Get-Content -LiteralPath "$source/BepInEx/config/ScienceBird.ScienceBirdTweaks.cfg"
$section = ''
$enabled = 0
foreach ($line in $science) {
    if ($line -match '^\s*\[(.+)\]\s*$') { $section = $Matches[1] }
    if ($line -match '^\s*Client-side Mode\s*=') {
        if ($section -cne 'Z. Technical' -or $line.Trim() -cne 'Client-side Mode = true') {
            throw 'ScienceBird client-side mode must be enabled in [Z. Technical] only.'
        }
        $enabled++
    }
}
if ($enabled -ne 1) { throw 'Expected one ScienceBird client-side switch.' }

$compression = if ([Enum]::GetNames([IO.Compression.CompressionLevel]) -contains 'SmallestSize') { [IO.Compression.CompressionLevel]::SmallestSize } else { [IO.Compression.CompressionLevel]::Optimal }
$out = Join-Path $root 'dist'
[IO.Directory]::CreateDirectory($out) | Out-Null
$path = Join-Path $out "ChocolateCookies-$name-$version.zip"
$stage = Join-Path $out ([IO.Path]::GetRandomFileName())
try {
    $zip = [IO.Compression.ZipFile]::Open($stage, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($entry in $entries.GetEnumerator()) {
            [IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                $zip, $entry.Value, $entry.Key, $compression) | Out-Null
        }
    } finally { $zip.Dispose() }
    [IO.File]::Move($stage, $path, $true)
} finally {
    if ([IO.File]::Exists($stage)) { [IO.File]::Delete($stage) }
}

# tcli uploads this exact ZIP. Keep manifest.json as the only source of metadata.
$metadata = @(
    '[config]'
    'schemaVersion = "0.0.1"'
    '[package]'
    'namespace = "ChocolateCookies"'
    "name = " + (ConvertTo-Json $name -Compress)
    "versionNumber = " + (ConvertTo-Json $version -Compress)
    "description = " + (ConvertTo-Json $manifest.description -Compress)
    "websiteUrl = " + (ConvertTo-Json $manifest.website_url -Compress)
    'containsNsfwContent = false'
    '[package.dependencies]'
    foreach ($dependency in $manifest.dependencies) {
        if ($dependency -cnotmatch '^([A-Za-z0-9_]+-[A-Za-z0-9_]+)-(\d+\.\d+\.\d+)$' -or
            $Matches[1] -ieq "ChocolateCookies-$name") { throw "Invalid dependency $dependency" }
        '"{0}" = "{1}"' -f $Matches[1], $Matches[2]
    }
    '[build]'
    'icon = "../CookiesClient/icon.png"'
    'readme = "../CookiesClient/README.md"'
    'outdir = "./build"'
    foreach ($entry in $entries.GetEnumerator()) {
        if ($entry.Key -in 'manifest.json', 'README.md', 'icon.png') { continue }
        $relative = [IO.Path]::GetRelativePath($source, $entry.Value).Replace('\', '/')
        '[[build.copy]]'
        "source = " + (ConvertTo-Json "../CookiesClient/$relative" -Compress)
        "target = " + (ConvertTo-Json $entry.Key -Compress)
    }
    '[publish]'
    'repository = "https://thunderstore.io"'
    'communities = ["lethal-company"]'
    '[publish.categories]'
    'lethal-company = ["modpacks", "clientside", "audio", "tools", "bepinex"]'
)
Set-Content -LiteralPath "$out/thunderstore.toml" -Value $metadata -Encoding utf8NoBOM
Write-Host "Created $path with $($entries.Count) files."
