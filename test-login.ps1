$csrf = "e0a8fd7f834b708ffa27966a5e4ae9f150a80ec493736d855de493fbc18ec1bd"
$body = "email=apitest%40example.com&password=testpass123&csrfToken=" + $csrf + "&callbackUrl=http%3A%2F%2Flocalhost%3A3000%2Fdashboard&json=true"
$sess = New-Object Microsoft.PowerShell.Commands.WebRequestSession
$response = Invoke-WebRequest -Uri 'http://localhost:3000/api/auth/callback/credentials' -Method Post -Body $body -ContentType 'application/x-www-form-urlencoded' -WebSession $sess -UseBasicParsing
$response.StatusCode
$response.Content
$sess.Cookies.GetCookies('http://localhost:3000')