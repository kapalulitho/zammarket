# Get CSRF token and login
$csrfResponse = Invoke-WebRequest -Uri 'http://localhost:3000/api/auth/csrf' -UseBasicParsing -SessionVariable sess
$csrfJson = $csrfResponse.Content | ConvertFrom-Json
$csrfToken = $csrfJson.csrfToken

$body = "email=testuser%40contractlens.io&password=testpass123&csrfToken=$csrfToken&callbackUrl=http%3A%2F%2Flocalhost%3A3000%2Fdashboard&json=true"
$loginResponse = Invoke-WebRequest -Uri 'http://localhost:3000/api/auth/callback/credentials' -Method Post -Body $body -ContentType 'application/x-www-form-urlencoded' -WebSession $sess -UseBasicParsing

Write-Host "Login Status: $($loginResponse.StatusCode)"

# Now upload a contract (PDF)
Write-Host "`nUploading PDF contract..."
$pdfPath = "C:\Users\kapalu\Documents\ZamMarket\contract-review-app\test-contracts\sample-nda.pdf"
$pdfBytes = [System.IO.File]::ReadAllBytes($pdfPath)
$pdfBase64 = [System.Convert]::ToBase64String($pdfBytes)

# Create multipart form data for file upload
$boundary = "----WebKitFormBoundary" + (-join ((48..57) + (65..90) + (97..122) | Get-Random -Count 16 | ForEach-Object { [char]$_ }))
$formData = @()
$formData += "--$boundary"
$formData += 'Content-Disposition: form-data; name="title"'
$formData += ""
$formData += "Test NDA Contract"
$formData += "--$boundary"
$formData += 'Content-Disposition: form-data; name="file"; filename="sample-nda.pdf"'
$formData += 'Content-Type: application/pdf'
$formData += ""
$formData += $pdfBase64
$formData += "--$boundary--"
$formData += ""

$formBody = $formData -join "`r`n"

$headers = @{
    "Content-Type" = "multipart/form-data; boundary=$boundary"
}

try {
    $uploadResponse = Invoke-WebRequest -Uri 'http://localhost:3000/api/contracts' -Method Post -Body $formBody -Headers $headers -WebSession $sess -UseBasicParsing
    Write-Host "Upload Status: $($uploadResponse.StatusCode)"
    Write-Host "Upload Response: $($uploadResponse.Content)"
} catch {
    Write-Host "Upload Error: $($_.Exception.Message)"
    if ($_.Exception.Response) {
        $stream = $_.Exception.Response.GetResponseStream()
        $reader = New-Object System.IO.StreamReader($stream)
        $errorBody = $reader.ReadToEnd()
        Write-Host "Error Response: $errorBody"
    }
}