#requires -Version 5.1
<#
  XANOUARSU TOOL - Windows API & Model Checker
  Compatible with OpenAI-style APIs exposing /models and /chat/completions
  or /responses. Model probes send a real short generation request and may
  incur provider charges; the script asks for confirmation before probing.
#>

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch {}
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}

$GreenIcon = [char]::ConvertFromUtf32(0x1F7E2)
$RedIcon   = [char]::ConvertFromUtf32(0x1F534)
$YellowIcon = [char]::ConvertFromUtf32(0x1F7E1)
$script:ApiKey = ''

function Show-Banner {
    Write-Host ''
    Write-Host ' █████╗ ██████╗ ██╗     ██████╗██╗  ██╗███████╗ ██████╗██╗  ██╗' -ForegroundColor Cyan
    Write-Host '██╔══██╗██╔══██╗██║    ██╔════╝██║  ██║██╔════╝██╔════╝██║ ██╔╝' -ForegroundColor Cyan
    Write-Host '███████║██████╔╝██║    ██║     ███████║█████╗  ██║     █████╔╝ ' -ForegroundColor Cyan
    Write-Host '██╔══██║██╔═══╝ ██║    ██║     ██╔══██║██╔══╝  ██║     ██╔═██╗ ' -ForegroundColor Cyan
    Write-Host '██║  ██║██║     ██║    ╚██████╗██║  ██║███████╗╚██████╗██║  ██╗' -ForegroundColor Cyan
    Write-Host '╚═╝  ╚═╝╚═╝     ╚═╝     ╚═════╝ ╚═╝  ╚═╝╚══════╝ ╚═════╝ ╚═╝  ╚═╝' -ForegroundColor Cyan
    Write-Host '                    XANOUARSU TOOL' -ForegroundColor Magenta
    Write-Host '                    © XANOUARSU TOOL - All rights reserved' -ForegroundColor DarkGray
    Write-Host '                    Copyright XANOUARSU TOOL' -ForegroundColor DarkGray
    Write-Host ''
}

function Join-ApiPath {
    param([string]$Base, [string]$Path)
    return ($Base.TrimEnd('/') + '/' + $Path.TrimStart('/'))
}

function Wait-ForAsyncRequest {
    param(
        [Parameter(Mandatory=$true)]$AsyncResult,
        [Parameter(Mandatory=$true)]$Request,
        [Parameter(Mandatory=$true)][string]$Status
    )
    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    while (-not $AsyncResult.AsyncWaitHandle.WaitOne(150)) {
        $seconds = $timer.Elapsed.TotalSeconds
        $percent = [math]::Min(95, [math]::Max(5, [int](($seconds / 3.0) * 90)))
        Write-Progress -Id 2 -Activity 'Waiting for API response' -Status ("{0} ({1:N1}s)" -f $Status, $seconds) -PercentComplete $percent
        if ($seconds -ge 30) {
            $Request.Abort()
            Write-Progress -Id 2 -Activity 'Waiting for API response' -Completed
            throw 'Request timed out after 30 seconds.'
        }
    }
    $timer.Stop()
    Write-Progress -Id 2 -Activity 'Waiting for API response' -Completed
}

function Invoke-ApiRequest {
    param(
        [Parameter(Mandatory=$true)][ValidateSet('GET','POST')][string]$Method,
        [Parameter(Mandatory=$true)][string]$Url,
        [object]$JsonBody = $null
    )
    $request = $null
    $response = $null
    $statusCode = 0
    $responseText = ''
    $elapsed = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $targetUri = $null
        if (-not [System.Uri]::TryCreate($Url, [System.UriKind]::Absolute, [ref]$targetUri)) {
            throw "Invalid absolute request URI: $Url"
        }
        $request = [System.Net.WebRequest]::Create($targetUri)
        if ($request -isnot [System.Net.HttpWebRequest]) {
            throw "Unsupported URI scheme in request URL: $($targetUri.Scheme)"
        }
        $request.Method = $Method
        $request.AllowAutoRedirect = $false
        $request.Timeout = 25000
        $request.ReadWriteTimeout = 25000
        $request.Accept = 'application/json'
        $request.Headers['Authorization'] = "Bearer $script:ApiKey"
        if ($Method -eq 'POST') {
            $request.ContentType = 'application/json; charset=utf-8'
            $json = ConvertTo-Json -InputObject $JsonBody -Depth 12 -Compress
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
            $request.ContentLength = $bytes.Length
            $streamAsync = $request.BeginGetRequestStream($null, $null)
            Wait-ForAsyncRequest -AsyncResult $streamAsync -Request $request -Status 'Sending the test request'
            $requestStream = $request.EndGetRequestStream($streamAsync)
            try { $requestStream.Write($bytes, 0, $bytes.Length) } finally { $requestStream.Dispose() }
        }
        $responseAsync = $request.BeginGetResponse($null, $null)
        Wait-ForAsyncRequest -AsyncResult $responseAsync -Request $request -Status 'Checking model response'
        $response = $request.EndGetResponse($responseAsync)
        $statusCode = [int]$response.StatusCode
        $stream = $response.GetResponseStream()
        if ($null -ne $stream) {
            $reader = New-Object System.IO.StreamReader($stream)
            try { $responseText = $reader.ReadToEnd() } finally { $reader.Dispose() }
        }
    }
    catch [System.Net.WebException] {
        $webResponse = $_.Exception.Response
        if ($null -ne $webResponse) {
            $response = $webResponse
            try { $statusCode = [int]$webResponse.StatusCode } catch {}
            try {
                $stream = $webResponse.GetResponseStream()
                if ($null -ne $stream) {
                    $reader = New-Object System.IO.StreamReader($stream)
                    try { $responseText = $reader.ReadToEnd() } finally { $reader.Dispose() }
                }
            } catch {}
        }
        else {
            $responseText = $_.Exception.Message
        }
    }
    catch {
        $responseText = $_.Exception.Message
    }
    finally {
        $elapsed.Stop()
        if ($null -ne $response) { try { $response.Close() } catch {} }
    }
    if ($script:ApiKey) { $responseText = $responseText.Replace($script:ApiKey, '[hidden]') }
    return [pscustomobject]@{
        StatusCode = $statusCode
        Body = $responseText
        Seconds = [math]::Round($elapsed.Elapsed.TotalSeconds, 2)
    }
}

function Get-ErrorMessage {
    param([string]$Body)
    if ([string]::IsNullOrWhiteSpace($Body)) { return 'No response was received or the request timed out.' }
    try {
        $obj = $Body | ConvertFrom-Json
        if ($obj.error -is [string] -and $obj.error) { return [string]$obj.error }
        if ($obj.error -and $obj.error.message) { return [string]$obj.error.message }
        if ($obj.message) { return [string]$obj.message }
    } catch {}
    $oneLine = ($Body -replace '[\r\n\t]+', ' ').Trim()
    if ($oneLine.Length -gt 220) { $oneLine = $oneLine.Substring(0,220) + '...' }
    return $oneLine
}

function Get-ModelIds {
    param([string]$JsonText)
    try { $obj = $JsonText | ConvertFrom-Json } catch { return @() }
    $items = $null
    if ($null -ne $obj.data) { $items = @($obj.data) }
    elseif ($null -ne $obj.models) { $items = @($obj.models) }
    else { return @() }
    $ids = @()
    foreach ($item in $items) {
        $id = $null
        if ($item -is [string]) { $id = $item }
        elseif ($null -ne $item.id) { $id = [string]$item.id }
        elseif ($null -ne $item.name) { $id = [string]$item.name }
        if (-not [string]::IsNullOrWhiteSpace($id)) {
            $id = $id -replace '[\x00-\x1F\x7F]', ''
            $ids += $id
        }
    }
    return $ids
}

function Get-ModelOutput {
    param([string]$JsonText)
    try { $obj = $JsonText | ConvertFrom-Json } catch { return '' }
    if ($obj.choices -and @($obj.choices).Count -gt 0) {
        $choice = @($obj.choices)[0]
        if ($choice.message -and $null -ne $choice.message.content) {
            if ($choice.message.content -is [string]) { return [string]$choice.message.content }
            return (ConvertTo-Json -InputObject $choice.message.content -Depth 6 -Compress)
        }
        if ($null -ne $choice.text) { return [string]$choice.text }
    }
    if ($obj.output_text) { return [string]$obj.output_text }
    if ($obj.output) {
        $texts = @()
        foreach ($block in @($obj.output)) {
            foreach ($content in @($block.content)) {
                if ($content.text) { $texts += [string]$content.text }
            }
        }
        if ($texts.Count -gt 0) { return ($texts -join ' ') }
    }
    return ''
}

function Get-ModelList {
    param([string]$BaseUrl)
    $trimmed = ([uri]$BaseUrl).AbsolutePath.TrimEnd('/')
    if ($trimmed -match '(?i)/v1$') {
        $paths = @('/models', '/v1/models')
    } else {
        $paths = @('/v1/models', '/models')
    }
    $seen = @{}
    foreach ($path in $paths) {
        $url = Join-ApiPath -Base $BaseUrl -Path $path
        if ($seen.ContainsKey($url)) { continue }
        $seen[$url] = $true
        Write-Host "  Checking model list: $url" -ForegroundColor DarkCyan
        $result = Invoke-ApiRequest -Method GET -Url $url
        if ($result.StatusCode -ge 200 -and $result.StatusCode -lt 300) {
            $ids = @(Get-ModelIds -JsonText $result.Body)
            if ($ids.Count -gt 0) {
                return [pscustomobject]@{ Models=$ids; Url=$url; Status=$result.StatusCode; Seconds=$result.Seconds }
            }
            Write-Host "  HTTP $($result.StatusCode) returned no data[].id or models[] in the JSON response." -ForegroundColor Yellow
        } else {
            $msg = Get-ErrorMessage -Body $result.Body
            Write-Host "  HTTP $($result.StatusCode): $msg" -ForegroundColor DarkYellow
        }
    }
    return $null
}

function Test-OneModel {
    param([string]$BaseUrl, [string]$ModelId)
    $trimmed = ([uri]$BaseUrl).AbsolutePath.TrimEnd('/')
    if ($trimmed -match '(?i)/v1$') {
        $chatPaths = @('/chat/completions', '/v1/chat/completions')
        $responsePaths = @('/responses', '/v1/responses')
    } else {
        $chatPaths = @('/v1/chat/completions', '/chat/completions')
        $responsePaths = @('/v1/responses', '/responses')
    }
    $tried = @{}
    $attempts = @()
    foreach ($path in ($chatPaths + $responsePaths)) {
        $url = Join-ApiPath -Base $BaseUrl -Path $path
        if ($tried.ContainsKey($url)) { continue }
        $tried[$url] = $true
        if ($path -match 'responses$') {
            $payload = @{ model=$ModelId; input='Reply with OK.'; max_output_tokens=8 }
        } else {
            $payload = @{ model=$ModelId; messages=@(@{ role='user'; content='Reply with OK.' }); max_tokens=8 }
        }
        $result = Invoke-ApiRequest -Method POST -Url $url -JsonBody $payload
        if ($result.StatusCode -ge 200 -and $result.StatusCode -lt 300) {
            $text = Get-ModelOutput -JsonText $result.Body
            return [pscustomobject]@{
                Ok=$true; Status=$result.StatusCode; Seconds=$result.Seconds
                Endpoint=$path; Output=$text; Message=''
            }
        }
        $message = Get-ErrorMessage -Body $result.Body
        $attempts += "HTTP $($result.StatusCode) $path — $message"
        # Try another compatible route only when this route/method is absent.
        if ($result.StatusCode -notin @(0,404,405)) { break }
    }
    $summary = ($attempts -join ' | ')
    if (-not $summary) { $summary = 'Could not reach a model test endpoint.' }
    return [pscustomobject]@{ Ok=$false; Status=0; Seconds=0; Endpoint=''; Output=''; Message=$summary }
}

function Read-ApiCredentials {
    while ($true) {
        $base = (Read-Host 'Enter API base URL (example: https://api.example.com or https://api.example.com/v1)').Trim().TrimEnd('/')
        $uri = $null
        if (-not [uri]::TryCreate($base, [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -notin @('http','https')) {
            Write-Host 'Invalid URL. Use an absolute http:// or https:// URL.' -ForegroundColor Red
            continue
        }
        if ($uri.Query -or $uri.Fragment -or $uri.UserInfo) {
            Write-Host 'Enter only the base URL; do not include a query, fragment, or embedded username/password.' -ForegroundColor Red
            continue
        }
        if ($uri.Scheme -eq 'http') {
            $confirm = Read-Host 'Warning: HTTP is unencrypted and may expose your key. Type YES to continue'
            if ($confirm -cne 'YES') { continue }
        }
        break
    }
    $secure = Read-Host 'Enter API key (input hidden)' -AsSecureString
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { $script:ApiKey = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
    if ([string]::IsNullOrWhiteSpace($script:ApiKey)) { throw 'API key cannot be empty.' }
    return $base
}

function Invoke-Check {
    Show-Banner
    Write-Host 'This checker retrieves the model list and automatically tests every listed model.' -ForegroundColor Gray
    Write-Host 'It sends one short real generation request per model. This may consume credits or incur charges.' -ForegroundColor Yellow
    Write-Host 'Press Ctrl+C to stop the scan at any time.' -ForegroundColor Yellow
    Write-Host ''
    $baseUrl = Read-ApiCredentials
    Write-Host ''
    Write-Host "Base URL: $baseUrl" -ForegroundColor Cyan
    $list = Get-ModelList -BaseUrl $baseUrl
    if ($null -eq $list) {
        Write-Host ''
        Write-Host 'Could not retrieve models. Check the base URL, API key, and API compatibility.' -ForegroundColor Red
        return
    }
    Write-Host ''
    $models = @($list.Models)
    $total = $models.Count
    Write-Host "Found $total models from $($list.Url) (HTTP $($list.Status)). Starting automatic tests..." -ForegroundColor Green
    Write-Host ''
    for ($i = 0; $i -lt $total; $i++) {
        $model = [string]$models[$i]
        $number = $i + 1
        $overall = [int](($i / [double]$total) * 100)
        Write-Progress -Id 1 -Activity 'Automatic model scan' -Status ("Model {0}/{1}: {2}" -f $number, $total, $model) -PercentComplete $overall
        Write-Host ("Checking model {0}/{1}: {2}" -f $number, $total, $model) -ForegroundColor DarkCyan
        try {
            $test = Test-OneModel -BaseUrl $baseUrl -ModelId $model
        } catch {
            $test = [pscustomobject]@{ Ok=$false; Status=0; Seconds=0; Endpoint=''; Output=''; Message=$_.Exception.Message }
        }
        $bar = '=' * 24
        if ($test.Ok) {
            $detail = "HTTP $($test.Status), $($test.Seconds)s, $($test.Endpoint)"
            if ($test.Output) {
                $cleanOutput = ($test.Output -replace '[\r\n\t]+',' ').Trim()
                if ($cleanOutput.Length -gt 160) { $cleanOutput = $cleanOutput.Substring(0,160) + '...' }
                Write-Host "[$bar] $GreenIcon $model — WORKING | $detail | Response: $cleanOutput" -ForegroundColor Green
            } else {
                Write-Host "[$bar] $GreenIcon $model — HTTP request succeeded | $detail (response text not recognized)" -ForegroundColor Green
            }
        } else {
            Write-Host "[$bar] $RedIcon $model — FAILED" -ForegroundColor Red
            Write-Host "    $($test.Message)" -ForegroundColor DarkRed
        }
    }
    Write-Progress -Id 1 -Activity 'Automatic model scan' -Completed
    Write-Host ''
    Write-Host '🟢 = successful generation response. 🔴 = request failed; review the details above.' -ForegroundColor Gray
    Write-Host 'A failure may indicate permissions, an unsupported endpoint, rate limiting, or model restrictions; it does not always mean the model is offline.' -ForegroundColor Gray
}

try {
    do {
        try { Invoke-Check }
        catch { Write-Host "Error: $($_.Exception.Message)" -ForegroundColor Red }
        finally { $script:ApiKey = '' }
        Write-Host ''
        Write-Host '------------------------------' -ForegroundColor DarkGray
        Write-Host 'N) New Check   X) Exit' -ForegroundColor Cyan
        $again = (Read-Host 'Choose N or X').Trim()
        while ($again -notmatch '^(?i:N|X)$') {
            Write-Host 'Invalid choice. Type N or X.' -ForegroundColor Yellow
            $again = (Read-Host 'Choose N or X').Trim()
        }
    } while ($again -match '^(?i:N)$')
    Write-Host ''
    Write-Host 'Check complete. Press Enter to close this window.' -ForegroundColor Gray
    [void](Read-Host)
}
catch {
    Write-Host "Unexpected error: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host 'Press Enter to close.' -ForegroundColor Gray
    [void](Read-Host)
}
finally {
    $script:ApiKey = ''
}
