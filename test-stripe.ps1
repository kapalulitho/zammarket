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

# Test Stripe checkout (should fail gracefully with placeholder keys)
Write-Host "`nTesting Stripe checkout..."
$curlCmd = "curl.exe -X POST http://localhost:3000/api/stripe/checkout -H `"Cookie: $cookieHeader`" -H `"Content-Type: application/json`" -d `"{`"priceId`":`"price_pro_monthly`"}`""
$stripeResult = Invoke-Expression $curlCmd
Write-Host "Stripe Checkout: $stripeResult"

# Test Stripe portal (should fail gracefully - no subscription)
Write-Host "`nTesting Stripe portal..."
$curlCmd2 = "curl.exe -X POST http://localhost:3000/api/stripe/portal -H `"Cookie: $cookieHeader`""
$portalResult = Invoke-Expression $curlCmd2
Write-Host "Stripe Portal: $portalResult"