# Get CSRF token and login
$csrfResponse = Invoke-WebRequest -Uri 'http://localhost:3000/api/auth/csrf' -UseBasicParsing -SessionVariable sess
$csrfJson = $csrfResponse.Content | ConvertFrom-Json
$csrfToken = $csrfJson.csrfToken

$body = "email=testuser%40contractlens.io&password=testpass123&csrfToken=$csrfToken&callbackUrl=http%3A%2F%2Flocalhost%3A3000%2Fdashboard&json=true"
$loginResponse = Invoke-WebRequest -Uri 'http://localhost:3000/api/auth/callback/credentials' -Method Post -Body $body -ContentType 'application/x-www-form-urlencoded' -WebSession $sess -UseBasicParsing

Write-Host "Login Status: $($loginResponse.StatusCode)"

# Get cookies from session
$cookieHeader = ""
$sess.Cookies.GetCookies('http://localhost:3000') | ForEach-Object {
    $cookieHeader += "$($_.Name)=$($_.Value); "
}
$cookieHeader = $cookieHeader.TrimEnd("; ")

# Fetch contracts list
Write-Host "`nFetching contracts list..."
$curlCmd = "curl.exe -X GET http://localhost:3000/api/contracts -H `"Cookie: $cookieHeader`""
$contractsResult = Invoke-Expression $curlCmd
Write-Host "Contracts: $contractsResult"

# Fetch specific contract detail (from the PDF upload result)
Write-Host "`nFetching contract detail..."
$curlCmd2 = "curl.exe -X GET http://localhost:3000/api/contracts/cmwwclwum000594dy05103rog -H `"Cookie: $cookieHeader`""
$detailResult = Invoke-Expression $curlCmd2
Write-Host "Detail: $detailResult"