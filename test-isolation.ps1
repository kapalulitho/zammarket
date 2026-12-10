# Register second user
Write-Host "Registering second user..."
$body2 = '{"name":"Test User 2","email":"testuser2@contractlens.io","password":"testpass123"}'
$regResponse2 = Invoke-WebRequest -Uri 'http://localhost:3000/api/auth/register' -Method Post -Body $body2 -ContentType 'application/json' -UseBasicParsing
Write-Host "Register Status: $($regResponse2.StatusCode)"
Write-Host "Register Response: $($regResponse2.Content)"

# Login second user
$csrfResponse2 = Invoke-WebRequest -Uri 'http://localhost:3000/api/auth/csrf' -UseBasicParsing -SessionVariable sess2
$csrfJson2 = $csrfResponse2.Content | ConvertFrom-Json
$csrfToken2 = $csrfJson2.csrfToken

$body2 = "email=testuser2%40contractlens.io&password=testpass123&csrfToken=$csrfToken2&callbackUrl=http%3A%2F%2Flocalhost%3A3000%2Fdashboard&json=true"
$loginResponse2 = Invoke-WebRequest -Uri 'http://localhost:3000/api/auth/callback/credentials' -Method Post -Body $body2 -ContentType 'application/x-www-form-urlencoded' -WebSession $sess2 -UseBasicParsing
Write-Host "`nLogin Status: $($loginResponse2.StatusCode)"

# Get cookies from session2
$cookieHeader2 = ""
$sess2.Cookies.GetCookies('http://localhost:3000') | ForEach-Object {
    $cookieHeader2 += "$($_.Name)=$($_.Value); "
}
$cookieHeader2 = $cookieHeader2.TrimEnd("; ")

# Fetch contracts list for second user (should be empty)
Write-Host "`nFetching contracts for second user..."
$curlCmd2 = "curl.exe -X GET http://localhost:3000/api/contracts -H `"Cookie: $cookieHeader2`""
$contractsResult2 = Invoke-Expression $curlCmd2
Write-Host "Contracts (user2): $contractsResult2"

# Try to access first user's contract (should fail or return 404)
Write-Host "`nTrying to access first user's contract..."
$curlCmd3 = "curl.exe -X GET http://localhost:3000/api/contracts/cmwwclwum000594dy05103rog -H `"Cookie: $cookieHeader2`""
$detailResult2 = Invoke-Expression $curlCmd3
Write-Host "Detail (user2 accessing user1 contract): $detailResult2"