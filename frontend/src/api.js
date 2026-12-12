
import { apiTokenRequest } from "./authConfig";

const API_BASE_URL = import.meta.env.VITE_API_BASE_URL?.replace(/\/$/, "");

const MAX_FILE_SIZE = 20 * 1024 * 1024;

const ALLOWED_CONTENT_TYPES = [
  "application/pdf",
  "text/plain",
  "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
  "application/vnd.openxmlformats-officedocument.presentationml.presentation",
];

async function getAccessToken(instance, account) {
  if (!instance || !account) {
    throw new Error("Please sign in with Microsoft first.");
  }

  try {
    const result = await instance.acquireTokenSilent({
      ...apiTokenRequest,
      account,
    });

    return result.accessToken;
  } catch (error) {
    console.error("Could not acquire API access token:", error);

    throw new Error(
  "Unable to obtain an API access token. Please sign out and sign in again.",
    { cause: error }
    );
  }
}

async function apiRequest(instance, account, path, options = {}) {
  if (!API_BASE_URL) {
    throw new Error("VITE_API_BASE_URL is missing from .env.local.");
  }

  const accessToken = await getAccessToken(instance, account);

  const headers = new Headers(options.headers || {});

  headers.set("Authorization", `Bearer ${accessToken}`);

  if (options.body !== undefined) {
    headers.set("Content-Type", "application/json");
  }

  let response;

  try {
    response = await fetch(`${API_BASE_URL}${path}`, {
      ...options,
      headers,
      body:
        options.body !== undefined
          ? JSON.stringify(options.body)
          : undefined,
    });
  } catch (error) {
    console.error("API network error:", error);
    throw new Error(
      "Could not connect to the StudyVault API.",
      { cause: error }
    );
  }

  const data = await response.json().catch(() => ({}));

  if (!response.ok) {
    throw new Error(
      data.error || `API request failed (${response.status}).`
    );
  }

  return data;
}

export function getTasks(instance, account) {
  return apiRequest(instance, account, "/tasks").then(
    (data) => data.tasks || []
  );
}

export function createTask(instance, account, task) {
  return apiRequest(instance, account, "/tasks", {
    method: "POST",
    body: {
      title: task.title,
      subject: task.subject || "",
    },
  });
}

export function updateTask(instance, account, taskId, done) {
  return apiRequest(
    instance,
    account,
    `/tasks/${encodeURIComponent(taskId)}`,
    {
      method: "PATCH",
      body: { done },
    }
  );
}

export function deleteTask(instance, account, taskId) {
  return apiRequest(
    instance,
    account,
    `/tasks/${encodeURIComponent(taskId)}`,
    {
      method: "DELETE",
    }
  );
}

export function getFiles(instance, account) {
  return apiRequest(instance, account, "/files").then(
    (data) => data.files || []
  );
}

export async function uploadFile(instance, account, file) {
  if (!file) {
    throw new Error("Please select a file.");
  }

  if (file.size === 0) {
    throw new Error("The selected file is empty.");
  }

  if (file.size > MAX_FILE_SIZE) {
    throw new Error("Files must be 20 MB or smaller.");
  }

  if (!ALLOWED_CONTENT_TYPES.includes(file.type)) {
    throw new Error("This file type is not supported.");
  }

  // Ask the API for a temporary, pre-signed S3 upload URL.
  const uploadInfo = await apiRequest(
    instance,
    account,
    "/files/upload-url",
    {
      method: "POST",
      body: {
        filename: file.name,
        contentType: file.type,
      },
    }
  );

  // Upload the actual file directly to private S3 storage.
  if (!uploadInfo.uploadFields) throw new Error("Upload policy unavailable. Please try again after deployment.");
  const form = new FormData();
  for (const [key, value] of Object.entries(uploadInfo.uploadFields)) form.append(key, value);
  form.append("file", file);
  const response = await fetch(uploadInfo.uploadUrl, { method: "POST", body: form });

  if (!response.ok) {
    throw new Error(
      `S3 upload failed (${response.status}).`
    );
  }

  return uploadInfo;
}
