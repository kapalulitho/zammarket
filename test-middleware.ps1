$routes = @("/dashboard", "/settings", "/api/contracts", "/api/usage", "/api/user/profile")
foreach ($route in $routes) {
    try {
        $response = Invoke-WebRequest -Uri "http://localhost:3000$route" -Method Get -UseBasicParsing -MaximumRedirection 0 -ErrorAction Stop
        Write-Host "${route}: Status $($response.StatusCode)"
    } catch {
        Write-Host "${route}: Status $($_.Exception.Response.StatusCode) - $($_.Exception.Response.StatusDescription)"
    }
}