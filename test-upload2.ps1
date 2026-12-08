# Get CSRF token and login
$csrfResponse = Invoke-WebRequest -Uri 'http://localhost:3000/api/auth/csrf' -UseBasicParsing -SessionVariable sess
$csrfJson = $csrfResponse.Content | ConvertFrom-Json
$csrfToken = $csrfJson.csrfToken

$body = "email=testuser%40contractlens.io&password=testpass123&csrfToken=$csrfToken&callbackUrl=http%3A%2F%2Flocalhost%3A3000%2Fdashboard&json=true"
$loginResponse = Invoke-WebRequest -Uri 'http://localhost:3000/api/auth/callback/credentials' -Method Post -Body $body -ContentType 'application/x-www-form-urlencoded' -WebSession $sess -UseBasicParsing

Write-Host "Login Status: $($loginResponse.StatusCode)"

# Now upload a contract (PDF) using proper multipart form data
Write-Host "`nUploading PDF contract..."
$pdfPath = "C:\Users\kapalu\Documents\ZamMarket\contract-review-app\test-contracts\sample-nda.pdf"
$pdfBytes = [System.IO.File]::ReadAllBytes($pdfPath)

# Use .NET's HttpClient for proper multipart upload
Add-Type -AssemblyName System.Net.Http

$client = New-Object System.Net.Http.HttpClient
$handler = New-Object System.Net.Http.HttpClientHandler
$handler.CookieContainer = New-Object System.Net.CookieContainer

# Copy cookies from session
$sess.Cookies.GetCookies('http://localhost:3000') | ForEach-Object {
    $cookie = New-Object System.Net.Cookie($_.Name, $_.Value, $_.Path, $_.Domain)
    $handler.CookieContainer.Add($cookie)
}

$client = New-Object System.Net.Http.HttpClient($handler)

$content = New-Object System.Net.Http.MultipartFormDataContent
$fileContent = New-Object System.Net.Http.ByteArrayContent($pdfBytes)
$fileContent.Headers.ContentType = New-Object System.Net.Http.Headers.MediaTypeHeaderValue('application/pdf')
$content.Add($fileContent, "file", "sample-nda.pdf")
$content.Add((New-Object System.Net.Http.StringContent("Test NDA Contract")), "title")

try {
    $response = $client.PostAsync("http://localhost:3000/api/contracts", $content).Result
    Write-Host "Upload Status: $($response.StatusCode)"
    $responseContent = $response.Content.ReadAsStringAsync().Result
    Write-Host "Upload Response: $responseContent"
} catch {
    Write-Host "Upload Error: $($_.Exception.Message)"
    if ($_.Exception.InnerException) {
        Write-Host "Inner: $($_.Exception.InnerException.Message)"
    }
}