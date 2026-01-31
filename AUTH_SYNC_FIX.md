# Authentication Credential Sharing Fix

## Problem Summary

The Swift app couldn't share authentication credentials between the WKWebView (where users log into localhost:3000) and the native API layer. This caused all API calls to fail with 401 Unauthorized errors.

### Root Cause

**1688 Extension (Working)**:
- Content script reads JWT from `localStorage.getItem('auth_token')`
- Sends it to backend with `Authorization: Bearer ${token}` header
- Backend returns plugin token stored in `chrome.storage.local`

**Swift App (Broken)**:
- User logs into localhost:3000 in WKWebView
- JWT is stored in WKWebView's localStorage
- Swift app's `ExtensionStorageManager` can't access WKWebView's localStorage
- API calls fail because `accessToken` is empty

## Solution Implemented

Added authentication synchronization methods to `WKBrowserAutomationManager.swift`:

### New Methods

#### 1. LocalStorage Access
```swift
// Read from localStorage
let token = try await browserManager.getLocalStorageItem(key: "auth_token")

// Write to localStorage
try await browserManager.setLocalStorageItem(key: "auth_token", value: token)

// Remove from localStorage
try await browserManager.removeLocalStorageItem(key: "auth_token")

// Get all keys
let keys = try await browserManager.getAllLocalStorageKeys()
```

#### 2. SessionStorage Access
```swift
// Read from sessionStorage
let token = try await browserManager.getSessionStorageItem(key: "auth_token")
```

#### 3. Cookie Management
```swift
// Read cookies
let cookies = try await browserManager.getCookies(domain: "localhost")

// Set cookies
try await browserManager.setCookie(
    name: "session",
    value: "xyz",
    domain: "localhost"
)
```

#### 4. Authentication Sync (Main Fix)
```swift
// Automatically extract JWT and sync to ExtensionStorageManager
let success = try await browserManager.syncAuthenticationState()
```

## How to Use

### After User Logs In

Call the sync method immediately after login:

```swift
// In your login completion handler
Task {
    do {
        let success = try await browserManager.syncAuthenticationState()
        if success {
            print("✅ Authentication synced successfully")
            // Now API calls will work
        } else {
            print("⚠️ No auth token found")
        }
    } catch {
        print("❌ Sync failed: \(error)")
    }
}
```

### Manual Token Extraction

If you need more control:

```swift
Task {
    do {
        // Try to get token directly
        if let token = try await browserManager.extractAuthToken() {
            // Store it manually
            await MainActor.run {
                ExtensionStorageManager.shared.saveAuthToken(token)
            }
            print("✅ Token extracted: \(token.prefix(20))...")
        }
    } catch {
        print("❌ Failed to extract token: \(error)")
    }
}
```

### Automatic Sync on Navigation

You can also sync after navigating to authenticated pages:

```swift
// After navigating to a protected page
try await browserManager.navigate(to: "http://localhost:3000/dashboard")

// Wait for page load, then sync
try await Task.sleep(nanoseconds: 500_000_000) // 0.5s
let success = try await browserManager.syncAuthenticationState()
```

## How It Works

### Token Extraction Flow

```
1. syncAuthenticationState() called
   ↓
2. Tries localStorage keys in order:
   - auth_token (your website's key)
   - access_token (common alternative)
   - jwt_token
   - token
   ↓
3. Falls back to sessionStorage if not found
   ↓
4. Validates JWT format (must have 3 parts)
   ↓
5. Stores in ExtensionStorageManager.accessToken
   ↓
6. All subsequent API calls use Bearer token
```

### Cookie Sync Flow

```
1. Website sets cookies on login
   ↓
2. WKWebView stores them in HTTPCookieStore
   ↓
3. getCokies() reads them from webview
   ↓
4. setCookie() writes them back to webview
   ↓
5. Cookies persist across sessions
```

## Integration Points

### Where to Call syncAuthenticationState()

1. **After Login Button Click**
   ```swift
   // In your WebView interaction handler
   try await browserManager.clickElement(index: loginButtonIndex, x: nil, y: nil)
   try await Task.sleep(nanoseconds: 1_000_000_000) // Wait for redirect
   _ = try await browserManager.syncAuthenticationState()
   ```

2. **After Navigation to Authenticated Pages**
   ```swift
   try await browserManager.navigate(to: "http://localhost:3000/dashboard")
   _ = try await browserManager.syncAuthenticationState()
   ```

3. **Before Making API Calls**
   ```swift
   // Ensure we have auth before API calls
   if !ExtensionStorageManager.shared.isAuthenticated {
       _ = try await browserManager.syncAuthenticationState()
   }
   ```

4. **On App Launch** (if keeping user logged in)
   ```swift
   // In your app initialization
   if let savedURL = UserDefaults.standard.string(forKey: "lastURL") {
       try await browserManager.navigate(to: savedURL)
       _ = try await browserManager.syncAuthenticationState()
   }
   ```

## Verification

### Check If Sync Worked

```swift
let storage = ExtensionStorageManager.shared
if storage.isAuthenticated {
    print("✅ User is authenticated")
    print("Token: \(storage.accessToken.prefix(20))...")
    print("Expires: \(storage.tokenExpiry?.description ?? "Unknown")")
} else {
    print("❌ Not authenticated")
}
```

### Debug Token Extraction

```swift
// Check what's in localStorage
let keys = try await browserManager.getAllLocalStorageKeys()
print("LocalStorage keys: \(keys)")

// Check specific key
if let token = try await browserManager.getLocalStorageItem(key: "auth_token") {
    print("Found token: \(token.prefix(20))...")
} else {
    print("No auth_token found")
}
```

## Comparison with 1688 Extension

| Feature | 1688 Extension | Swift App (Now) |
|---------|----------------|-----------------|
| Read localStorage | ✅ JavaScript direct | ✅ Via evaluateJavaScript |
| Read cookies | ✅ chrome.cookies API | ✅ WKHTTPCookieStore |
| Token storage | ✅ chrome.storage.local | ✅ ExtensionStorageManager |
| Auto-sync | ✅ On page load | ⚠️ Manual call needed |
| API auth | ✅ Bearer token | ✅ Bearer token |

## Common Issues

### Issue: "No auth token found"

**Cause**: localStorage key name doesn't match

**Solution**:
```swift
// Check what keys are available
let keys = try await browserManager.getAllLocalStorageKeys()
print("Available keys: \(keys)")

// Add your key to the extractAuthToken() method
```

### Issue: "Token found but doesn't appear to be a valid JWT"

**Cause**: Token format is different than expected

**Solution**:
```swift
// Inspect the token
if let token = try await browserManager.getLocalStorageItem(key: "auth_token") {
    print("Token: \(token)")
    print("Components: \(token.components(separatedBy: ".").count)")
}
```

### Issue: Token works in webview but not in API calls

**Cause**: URLSession doesn't share cookies with WKWebView

**Solution**: Ensure you're using `addAuthHeader()` in your API requests:

```swift
// In Product1688APIService.swift
private func addAuthHeader(to request: inout URLRequest) async {
    let storage = await MainActor.run { ExtensionStorageManager.shared }
    let token = await MainActor.run { storage.accessToken }

    if !token.isEmpty {
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    }
}
```

## Next Steps

1. ✅ Methods added to WKBrowserAutomationManager
2. ⚠️ Add sync calls after login actions
3. ⚠️ Test API calls after sync
4. ⚠️ Handle token expiration
5. ⚠️ Consider automatic sync on navigation

## Files Modified

- `Ollama UI/Managers/WKBrowserAutomationManager.swift`
  - Added localStorage access methods
  - Added sessionStorage access methods
  - Added cookie management methods
  - Added authentication sync methods

## Testing Checklist

- [ ] Can read localStorage after login
- [ ] syncAuthenticationState() returns true
- [ ] ExtensionStorageManager.isAuthenticated is true
- [ ] API calls succeed with Bearer token
- [ ] Token persists across app restarts
- [ ] Cookie sync works for session-based auth
