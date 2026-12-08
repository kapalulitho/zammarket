# Get CSRF token and login
$csrfResponse = Invoke-WebRequest -Uri 'http://localhost:3000/api/auth/csrf' -UseBasicParsing -SessionVariable sess
$csrfJson = $csrfResponse.Content | ConvertFrom-Json
$csrfToken = $csrfJson.csrfToken

$body = "email=testuser%40contractlens.io&password=testpass123&csrfToken=$csrfToken&callbackUrl=http%3A%2F%2Flocalhost%3A3000%2Fdashboard&json=true"
$loginResponse = Invoke-WebRequest -Uri 'http://localhost:3000/api/auth/callback/credentials' -Method Post -Body $body -ContentType 'application/x-www-form-urlencoded' -WebSession $sess -UseBasicParsing

Write-Host "Login Status: $($loginResponse.StatusCode)"

# Upload using curl.exe which handles multipart properly
Write-Host "`nUploading PDF contract..."
$pdfPath = "C:\Users\kapalu\Documents\ZamMarket\contract-review-app\test-contracts\sample-nda.pdf"

# Get cookies from session
$cookieHeader = ""
$sess.Cookies.GetCookies('http://localhost:3000') | ForEach-Object {
    $cookieHeader += "$($_.Name)=$($_.Value); "
}
$cookieHeader = $cookieHeader.TrimEnd("; ")

Write-Host "Cookie: $cookieHeader"

# Use curl for multipart upload
$curlCmd = "curl.exe -X POST http://localhost:3000/api/contracts -H `"Cookie: $cookieHeader`" -F `"title=Test NDA Contract`" -F `"file=@$pdfPath`""
Write-Host "Running: $curlCmd"
$uploadResult = Invoke-Expression $curlCmd
Write-Host "Upload Result: $uploadResult"