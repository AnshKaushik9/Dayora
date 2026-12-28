[CmdletBinding()]
param(
    [string] $ExpectedProjectRef,
    [string] $ConfigPath = (Join-Path $PSScriptRoot '..\config\dayora.dev.local.json'),
    [switch] $CheckEndpoint
)

$ErrorActionPreference = 'Stop'

if ($ExpectedProjectRef -cnotmatch '^[a-z0-9]{20}$') {
    throw 'Development configuration requires the independently verified Supabase project reference.'
}

try {
    $config = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json -AsHashtable
} catch {
    throw 'Development configuration is missing, unreadable or invalid JSON. See ENVIRONMENT_CONFIGURATION.md.'
}

# The web client ID is public. A client secret never belongs in this file.
$google = if ($config -is [System.Collections.IDictionary]) { $config['GOOGLE_WEB_CLIENT_ID'] }
$fields = if ($null -ne $google) { 3 } else { 2 }
if ($config -isnot [System.Collections.IDictionary] -or $config.Count -ne $fields -or
    -not ($config.Keys -ccontains 'SUPABASE_URL') -or
    -not ($config.Keys -ccontains 'SUPABASE_PUBLISHABLE_KEY') -or
    $config.SUPABASE_URL -isnot [string] -or $config.SUPABASE_PUBLISHABLE_KEY -isnot [string]) {
    throw 'Development configuration must contain exactly SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY as JSON strings, and optionally GOOGLE_WEB_CLIENT_ID.'
}

$expectedUrl = "https://$ExpectedProjectRef.supabase.co"
if ($config.SUPABASE_URL -cne $expectedUrl) {
    throw 'Development URL must be the exact HTTPS origin for the pinned development project.'
}

if ($config.SUPABASE_PUBLISHABLE_KEY -cnotmatch '^sb_publishable_[A-Za-z0-9_-]{16,}$') {
    throw 'Development configuration requires a current Supabase publishable client key.'
}

if ($null -ne $google -and ($google -isnot [string] -or
    $google -cnotmatch '^[0-9]{6,20}-[a-z0-9]{16,64}\.apps\.googleusercontent\.com$')) {
    throw 'GOOGLE_WEB_CLIENT_ID must be a client ID of the type Web application, never a client secret.'
}

Write-Output 'Local development configuration matches the supplied project pin and publishable key format.'
if (-not $CheckEndpoint) {
    return
}

foreach ($route in @('health', 'settings')) {
    $request = @{
        Uri = "$expectedUrl/auth/v1/$route"
        Method = 'Get'
        Headers = @{ apikey = $config.SUPABASE_PUBLISHABLE_KEY }
        SkipHttpErrorCheck = $true
        MaximumRedirection = 0
        TimeoutSec = 15
        ErrorAction = 'Stop'
    }
    try {
        $response = Invoke-WebRequest @request
    } catch {
        throw "Auth $route request could not complete. Check DNS, network, TLS and unexpected redirects."
    }

    switch ([int] $response.StatusCode) {
        200 { }
        { $_ -in 401, 403 } { throw "Auth $route HTTP $_. The gateway rejected authorization for this project." }
        404 { throw "Auth $route HTTP 404. Confirm the project reference and service availability." }
        540 { throw "Auth $route HTTP 540. Supabase reports that the project is paused." }
        { $_ -ge 500 -and $_ -lt 600 } {
            throw "Auth $route HTTP $_. Check dashboard status for a service incident."
        }
        default { throw "Auth $route returned unexpected HTTP $_." }
    }

    try {
        $body = $response.Content | ConvertFrom-Json -AsHashtable
    } catch {
        throw "Auth $route did not return valid JSON."
    }
    if ($body -isnot [System.Collections.IDictionary]) {
        throw "Auth $route did not return the expected JSON object."
    }

    if ($route -eq 'health') {
        if ($body.name -cne 'GoTrue' -or $body.version -isnot [string] -or -not $body.version) {
            throw 'Auth health did not return the expected service identity.'
        }
        Write-Output 'Auth health HTTP 200 (GoTrue).'
    } else {
        if ($body.external -isnot [System.Collections.IDictionary] -or
            $body.external.email -isnot [bool] -or $body.external.google -isnot [bool] -or
            $body.mailer_autoconfirm -isnot [bool] -or $body.disable_signup -isnot [bool]) {
            throw 'Auth settings did not return the expected provider flags.'
        }
        $providerSummary = 'Auth settings HTTP 200. Email: {0}. Confirm email: {1}. Signups: {2}. Google: {3}.'
        Write-Output ($providerSummary -f $body.external.email, (-not $body.mailer_autoconfirm),
            (-not $body.disable_signup), $body.external.google)
        if (($null -ne $google) -ne $body.external.google) {
            Write-Warning 'Google Sign-In needs both the client ID in this file and the enabled provider in Supabase.'
        }
    }
}
