#Requires -Version 7.0
# Run only on an approved, isolated Windows signing host against a reviewed checkout.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if (-not $IsWindows) { throw 'Windows with the Windows SDK is required.' }
Set-Location -LiteralPath (Split-Path -Parent $PSScriptRoot)
$tool = (Get-Command signtool.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
if ($env:OWA_SIGNER -notmatch '^[a-f0-9]{40}$') { throw 'Set OWA_SIGNER to the approved certificate thumbprint.' }
$env:OWA_SIGNER = $env:OWA_SIGNER.ToUpperInvariant()
$env:OWA_ARCH = 'x64'
& node -e "require('./electron-builder.signed.cjs')"
if ($LASTEXITCODE -ne 0) { throw 'Invalid signing configuration.' }
$cert = Get-Item -LiteralPath "Cert:\CurrentUser\My\$env:OWA_SIGNER"
$now = Get-Date
$eku = $cert.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.37' }
if ($cert.Subject -eq $cert.Issuer -or -not $cert.Verify() -or -not $cert.HasPrivateKey -or $cert.NotBefore -gt $now -or $cert.NotAfter -le $now -or
    -not $eku -or '1.3.6.1.5.5.7.3.3' -notin $eku.EnhancedKeyUsages.Value) {
    throw 'Expected a current Code Signing identity in CurrentUser\My on the signing host.'
}
if ($env:ELECTRON_BUILDER_OFFLINE -eq 'true') { throw 'Trusted timestamping is required.' }

function Assert-Signed([string]$File) {
    $path = (Resolve-Path -LiteralPath $File).Path
    & $tool verify /pa /all /tw $path
    if ($LASTEXITCODE -ne 0) { throw "Invalid or missing timestamped signature on $File" }
    $signature = Get-AuthenticodeSignature -LiteralPath $path
    if ($signature.Status -ne 'Valid' -or $signature.SignatureType -ne 'Authenticode' -or
        $signature.SignerCertificate.Thumbprint -ne $env:OWA_SIGNER -or -not $signature.TimeStamperCertificate) {
        throw "Untrusted or unexpected signer on $File"
    }
}

$version = (Get-Content -Raw -LiteralPath package.json | ConvertFrom-Json).version
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw 'Expected a stable version.' }
$ready = "release/signed-$version"
$staging = 'release/signing'
if ((Test-Path $ready) -or (Test-Path $staging)) { throw 'Use a fresh checkout. Existing output will not be overwritten.' }
$null = New-Item -ItemType Directory -Path "$staging/verified" -Force
& node scripts/check-signed-config.cjs
if ($LASTEXITCODE -ne 0) { throw 'Signing configuration check failed.' }
& yarn test
if ($LASTEXITCODE -ne 0) { throw 'Tests failed.' }
& yarn build
if ($LASTEXITCODE -ne 0) { throw 'Application build failed.' }
& yarn build:mcp:standalone
if ($LASTEXITCODE -ne 0) { throw 'Adapter build failed.' }

$paths = @{}
foreach ($arch in @('x64','arm64')) {
    $folder = "dist/mcp-standalone/$arch"
    $paths[$arch] = (Resolve-Path "$folder/owa-widget-mcp.exe").Path
    & $tool sign /s My /sha1 $env:OWA_SIGNER /fd SHA256 /tr $env:OWA_TSA /td SHA256 $paths[$arch]
    if ($LASTEXITCODE -ne 0) { throw "Could not sign adapter for $arch" }
    Assert-Signed $paths[$arch]
}
& node scripts/check-mcp-sea.mjs $paths.x64 $paths.arm64
if ($LASTEXITCODE -ne 0) { throw 'Signed adapter smoke test failed.' }

$apps = @()
$checksums = @()
foreach ($arch in @('x64','arm64')) {
    $env:OWA_ARCH = $arch
    $suffix = if ($arch -eq 'arm64') { '-arm64' } else { '' }
    $setup = "OWA-Widget-Setup-$version$suffix.exe"
    $output = "$staging/$arch"
    $app = "$output/win$suffix-unpacked/OWA Widget.exe"
    & yarn electron-builder --win nsis "--$arch" --config electron-builder.signed.cjs --publish never
    if ($LASTEXITCODE -ne 0) { throw "Packaging failed for $arch" }
    Assert-Signed $app
    Assert-Signed $paths[$arch]
    $bundled = "$output/win$suffix-unpacked/resources/mcp/owa-widget-mcp.exe"
    Assert-Signed $bundled
    if ((Get-FileHash -LiteralPath $bundled).Hash -ne (Get-FileHash -LiteralPath $paths[$arch]).Hash) {
        throw "Unexpected bundled adapter for $arch"
    }
    $apps += $app
    $archive = "OWA-Widget-MCP-$version-$arch.zip"
    $adapterDir = "dist/mcp-standalone/$arch"
    $archivePath = "$staging/verified/$archive"
    Compress-Archive -LiteralPath @($paths[$arch], "$adapterDir/NODE-LICENSE.txt", 'LICENSE', 'THIRD_PARTY_NOTICES.txt') -DestinationPath $archivePath
    Expand-Archive -LiteralPath $archivePath -DestinationPath "$output/adapter-check"
    Assert-Signed "$output/adapter-check/owa-widget-mcp.exe"
    $checksums += (Get-FileHash -Algorithm SHA256 -LiteralPath $archivePath).Hash.ToLowerInvariant() + "  $archive"

    $dest = "$staging/verified/$setup"
    Copy-Item -LiteralPath "$output/$setup" -Destination $dest
    Assert-Signed $dest
    $checksums += (Get-FileHash -Algorithm SHA256 -LiteralPath $dest).Hash.ToLowerInvariant() + "  $setup"
    Write-Host "$arch SHA256 app $((Get-FileHash -LiteralPath $app).Hash) adapter $((Get-FileHash -LiteralPath $paths[$arch]).Hash)"
}
& node scripts/check-fuses.mjs @apps
if ($LASTEXITCODE -ne 0) { throw 'Electron fuse validation failed.' }
$checksums | Set-Content -LiteralPath "$staging/verified/SHA256SUMS.txt" -Encoding ascii
Move-Item -LiteralPath "$staging/verified" -Destination $ready
Write-Host "Signed installers and separate MCP archives for Windows QA: $ready"
