
const tenantId = import.meta.env.VITE_ENTRA_TENANT_ID;
const frontendClientId = import.meta.env.VITE_ENTRA_FRONTEND_CLIENT_ID;
const apiScope = import.meta.env.VITE_ENTRA_API_SCOPE;

if (!tenantId || !frontendClientId || !apiScope) {
  throw new Error("Missing Microsoft Entra configuration in .env.local");
}

const redirectUri = `${window.location.origin}/redirect.html`;

export const msalConfig = {
  auth: {
    clientId: frontendClientId,
    authority: `https://login.microsoftonline.com/${tenantId}`,
    redirectUri,
    postLogoutRedirectUri: redirectUri,
  },
  cache: {
    cacheLocation: "sessionStorage",
    storeAuthStateInCookie: false,
  },
};

// Request the API permission during the initial sign-in.
export const loginRequest = {
  scopes: ["openid", "profile", apiScope],
};

// Reuse this for subsequent API token requests.
export const apiTokenRequest = {
  scopes: [apiScope],
};
