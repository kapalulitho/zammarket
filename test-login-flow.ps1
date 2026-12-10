# Get CSRF token
$csrfResponse = Invoke-WebRequest -Uri 'http://localhost:3000/api/auth/csrf' -UseBasicParsing -SessionVariable sess
$csrfJson = $csrfResponse.Content | ConvertFrom-Json
$csrfToken = $csrfJson.csrfToken
Write-Host "CSRF Token: $csrfToken"

# Show cookies received
$sess.Cookies.GetCookies('http://localhost:3000') | ForEach-Object { Write-Host "Cookie: $($_.Name)=$($_.Value)" }

# Now POST to callback/credentials with the CSRF token in form body AND the cookie
$body = "email=testuser%40contractlens.io&password=testpass123&csrfToken=$csrfToken&callbackUrl=http%3A%2F%2Flocalhost%3A3000%2Fdashboard&json=true"
Write-Host "Posting to callback/credentials..."

$response = Invoke-WebRequest -Uri 'http://localhost:3000/api/auth/callback/credentials' -Method Post -Body $body -ContentType 'application/x-www-form-urlencoded' -WebSession $sess -UseBasicParsing

Write-Host "Status: $($response.StatusCode)"
Write-Host "Content length: $($response.Content.Length)"

# Check if we got session cookies
$sess.Cookies.GetCookies('http://localhost:3000') | ForEach-Object { Write-Host "Cookie: $($_.Name)=$($_.Value)" }

# Try to access dashboard with the session
Write-Host "`nTrying to access dashboard..."
$dashResponse = Invoke-WebRequest -Uri 'http://localhost:3000/dashboard' -WebSession $sess -UseBasicParsing
Write-Host "Dashboard Status: $($dashResponse.StatusCode)"
if ($dashResponse.StatusCode -eq 200) {
    Write-Host "SUCCESS: Dashboard accessible with session!"
} else {
    Write-Host "Dashboard content preview: $($dashResponse.Content.Substring(0, [Math]::Min(500, $dashResponse.Content.Length)))"
}