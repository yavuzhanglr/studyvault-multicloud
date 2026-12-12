
import ReactGA from "react-ga4";
import { useState, useRef, useEffect } from "react";
import { useMsal, useIsAuthenticated } from "@azure/msal-react";
import { loginRequest } from "./authConfig";
import {
  getTasks,
  createTask,
  updateTask,
  deleteTask,
  getFiles,
  uploadFile,
} from "./api";
import "./App.css";

// Convert the backend's DynamoDB task format into the frontend format.
function normalizeTask(task) {
  return {
    ...task,
    id:
      task.taskId ||
      task.id ||
      task.SK?.replace("TASK#", ""),
    done: Boolean(task.done),
    subject: task.subject || "General",
  };
}

function formatFileSize(bytes) {
  if (bytes === undefined || bytes === null) return "";

  if (bytes < 1024) return `${bytes} B`;

  if (bytes < 1024 * 1024) {
    return `${(bytes / 1024).toFixed(1)} KB`;
  }

  return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
}

function App() {
  const { instance, accounts } = useMsal();
  const isAuthenticated = useIsAuthenticated();

  const account = instance.getActiveAccount() || accounts[0] || null;
  const accountKey =
    account?.homeAccountId ||
    account?.localAccountId ||
    account?.username ||
    null;

  const navButtonStyle = {
    background: "transparent",
    border: "none",
    color: "inherit",
    width: "100%",
    textAlign: "left",
    cursor: "pointer",
    font: "inherit",
  };

  // Cloud-backed application data.
  const [tasks, setTasks] = useState([]);
  const [files, setFiles] = useState([]);
  const [activeView, setActiveView] = useState("dashboard");

  const [tasksLoading, setTasksLoading] = useState(false);
  const [filesLoading, setFilesLoading] = useState(false);

  const [taskSaving, setTaskSaving] = useState(false);
  const [busyTaskIds, setBusyTaskIds] = useState(() => new Set());

  const [taskError, setTaskError] = useState("");
  const [fileError, setFileError] = useState("");

  // Task form.
  const [newTask, setNewTask] = useState("");
  const [subject, setSubject] = useState("General");

  // File upload.
  const [selectedFile, setSelectedFile] = useState(null);
  const [uploading, setUploading] = useState(false);
  const fileInputRef = useRef(null);

  // General application messages.
  const [appMessage, setAppMessage] = useState("");
  const [appMessageType, setAppMessageType] = useState("success");

  // Authentication messages and operation state.
  const [authMessage, setAuthMessage] = useState("");
  const [authAction, setAuthAction] = useState(null);
  const authActionRef = useRef(null);

  // GA4 initialization and page-view tracking guards.
  const analyticsInitializedRef = useRef(false);
  const lastTrackedViewRef = useRef(null);

  const completed = tasks.filter((task) => task.done).length;
  const pending = tasks.length - completed;

  // Initialize Google Analytics once.
  useEffect(() => {
  const measurementId = import.meta.env.VITE_GA_MEASUREMENT_ID;


  if (!measurementId) {
    console.warn("[GA4] Measurement ID is missing.");
    return;
  }

  if (analyticsInitializedRef.current) return;

  try {
    ReactGA.initialize(measurementId, {
      gtagOptions: {
        send_page_view: false,
      },
    });

    analyticsInitializedRef.current = true;

  } catch (error) {
    console.error("[GA4] Initialization failed:", error);
  }
}, []);

  // Send a page-view event whenever the user changes application views.
  useEffect(() => {
    if (!analyticsInitializedRef.current) return;

    // Avoid duplicate initial page views in React Strict Mode.
    if (lastTrackedViewRef.current === activeView) return;

    const pageTitles = {
      dashboard: "Dashboard",
      tasks: "My Tasks",
      materials: "Study Materials",
    };

    try {
      ReactGA.send({
        hitType: "pageview",
        page: `/${activeView}`,
        title: `StudyVault - ${pageTitles[activeView]}`,
      });

      lastTrackedViewRef.current = activeView;
    } catch (error) {
      console.warn("Could not send GA4 page view:", error);
    }
  }, [activeView]);

  // Safely send a custom GA4 event.
  // Analytics failures must never interrupt normal application operations.
  function trackAnalyticsEvent(eventName, parameters = {}) {
    if (!analyticsInitializedRef.current) return;

    try {
      ReactGA.event(eventName, parameters);
    } catch (error) {
      console.warn(`Could not send GA4 event "${eventName}":`, error);
    }
  }

  // Determine whether any files still need processing.
  const hasUploadingFiles = files.some(
    (file) => file.status === "UPLOADING"
  );

  
  // Load tasks and files whenever the authenticated account changes.
  useEffect(() => {
    let cancelled = false;

    if (!isAuthenticated || !accountKey) {
      return;
    }

    // Resolve the account from MSAL using its stable identifier.
    const currentAccount =
      instance.getActiveAccount() ||
      instance.getAllAccounts().find(
        (candidate) =>
          (candidate.homeAccountId ||
            candidate.localAccountId ||
            candidate.username) === accountKey
      );

    if (!currentAccount) {
      return;
    }

    async function loadData() {
      setTasksLoading(true);
      setFilesLoading(true);
      setTaskError("");
      setFileError("");

      const taskPromise = getTasks(instance, currentAccount)
        .then((items) => {
          if (!cancelled) {
            setTasks(items.map(normalizeTask));
          }
        })
        .catch((error) => {
          console.error("Could not load tasks:", error);

          if (!cancelled) {
            setTaskError(error.message || "Could not load your tasks.");
          }
        })
        .finally(() => {
          if (!cancelled) {
            setTasksLoading(false);
          }
        });

      const filePromise = getFiles(instance, currentAccount)
        .then((items) => {
          if (!cancelled) {
            setFiles(items);
          }
        })
        .catch((error) => {
          console.error("Could not load files:", error);

          if (!cancelled) {
            setFileError(
              error.message || "Could not load your study materials."
            );
          }
        })
        .finally(() => {
          if (!cancelled) {
            setFilesLoading(false);
          }
        });

      await Promise.all([taskPromise, filePromise]);
    }

    loadData();

    return () => {
      cancelled = true;
    };
  }, [isAuthenticated, accountKey, instance]);


  
  // Automatically poll file processing status.
  // Poll every 2.5 seconds while at least one file is UPLOADING.
  useEffect(() => {
    if (!isAuthenticated || !accountKey || !hasUploadingFiles) {
      return;
    }

    const currentAccount =
      instance.getActiveAccount() ||
      instance.getAllAccounts().find(
        (candidate) =>
          (candidate.homeAccountId ||
            candidate.localAccountId ||
            candidate.username) === accountKey
      );

    if (!currentAccount) {
      return;
    }

    let cancelled = false;
    let timeoutId;

    async function pollFiles() {
      try {
        const latestFiles = await getFiles(instance, currentAccount);

        if (cancelled) return;

        setFiles(latestFiles);

        const stillUploading = latestFiles.some(
          (file) => file.status === "UPLOADING"
        );

        if (stillUploading && !cancelled) {
          timeoutId = window.setTimeout(pollFiles, 2500);
        }
      } catch (error) {
        console.error("File status polling failed:", error);

        if (!cancelled) {
          timeoutId = window.setTimeout(pollFiles, 5000);
        }
      }
    }

    timeoutId = window.setTimeout(pollFiles, 2500);

    return () => {
      cancelled = true;
      window.clearTimeout(timeoutId);
    };
  }, [isAuthenticated, accountKey, instance, hasUploadingFiles]);


  // Microsoft sign-in.
  async function signIn() {
    if (authActionRef.current === "signIn") return;

    authActionRef.current = "signIn";
    setAuthAction("signIn");
    setAuthMessage("");

    try {
      const result = await instance.loginPopup({
        ...loginRequest,
        prompt: "select_account",
        overrideInteractionInProgress: true,
      });

      if (result.account) {
        instance.setActiveAccount(result.account);
      }

      if (!result.accessToken) {
        throw new Error(
          "Microsoft did not return a StudyVault API access token."
        );
      }

      setAuthMessage(
        "Microsoft sign-in successful. StudyVault API access granted."
      );
    } catch (error) {
      console.error("Microsoft sign-in failed:", error);

      if (authActionRef.current === "signIn") {
        setAuthMessage(
          error.message || "Sign-in failed. Please try again."
        );
      }
    } finally {
      if (authActionRef.current === "signIn") {
        authActionRef.current = null;
        setAuthAction(null);
      }
    }
  }

  // Microsoft sign-out.
  async function signOut() {
    if (!account || authActionRef.current !== null) return;

    authActionRef.current = "signOut";
    setAuthAction("signOut");
    setAuthMessage("");

    try {
      await instance.logoutPopup({
        account,
        postLogoutRedirectUri: `${window.location.origin}/redirect.html`,
      });

      instance.setActiveAccount(null);

      // Clear account-specific data and loading state.
setTasks([]);
setFiles([]);

setTasksLoading(false);
setFilesLoading(false);

setTaskError("");
setFileError("");

setSelectedFile(null);

      setAuthMessage(
        "You have successfully signed out of Microsoft."
      );
    } catch (error) {
      console.error("Microsoft sign-out failed:", error);

      if (authActionRef.current === "signOut") {
        setAuthMessage(
          error.message || "Sign-out failed. Please try again."
        );
      }
    } finally {
      if (authActionRef.current === "signOut") {
        authActionRef.current = null;
        setAuthAction(null);
      }
    }
  }

  // Add a task to DynamoDB through the API.
  async function addTask(event) {
    event.preventDefault();

    if (!newTask.trim()) return;

    if (!isAuthenticated || !account) {
      setTaskError("Sign in with Microsoft before adding tasks.");
      return;
    }

    setTaskSaving(true);
    setTaskError("");
    setAppMessage("");

    try {
      const createdTask = await createTask(instance, account, {
        title: newTask.trim(),
        subject,
      });

      // Track the event only after AWS successfully creates the task.
      trackAnalyticsEvent("task_created", {
        subject,
      });

      setTasks((current) => [
        ...current,
        normalizeTask(createdTask),
      ]);

      setNewTask("");

      setAppMessage("Your task has been saved to the cloud.");
      setAppMessageType("success");
    } catch (error) {
      console.error("Could not create task:", error);
      setTaskError(error.message || "Could not create the task.");
    } finally {
      setTaskSaving(false);
    }
  }

  // Toggle task completion in DynamoDB.
  async function toggleTask(id) {
    if (!isAuthenticated || !account || busyTaskIds.has(id)) return;

    const task = tasks.find((item) => item.id === id);
    if (!task) return;

    setBusyTaskIds((current) => new Set(current).add(id));
    setTaskError("");
    setAppMessage("");

    try {
      const updatedTask = await updateTask(
        instance,
        account,
        id,
        !task.done
      );

      const normalized = normalizeTask(updatedTask);

      setTasks((current) =>
        current.map((item) =>
          item.id === id ? normalized : item
        )
      );
    } catch (error) {
      console.error("Could not update task:", error);
      setTaskError(error.message || "Could not update the task.");
    } finally {
      setBusyTaskIds((current) => {
        const next = new Set(current);
        next.delete(id);
        return next;
      });
    }
  }

  // Delete a task from DynamoDB.
  async function removeTask(id) {
    if (!isAuthenticated || !account || busyTaskIds.has(id)) return;

    setBusyTaskIds((current) => new Set(current).add(id));
    setTaskError("");
    setAppMessage("");

    try {
      await deleteTask(instance, account, id);

      setTasks((current) =>
        current.filter((task) => task.id !== id)
      );

      setAppMessage("Task deleted successfully.");
      setAppMessageType("success");
    } catch (error) {
      console.error("Could not delete task:", error);
      setTaskError(error.message || "Could not delete the task.");
    } finally {
      setBusyTaskIds((current) => {
        const next = new Set(current);
        next.delete(id);
        return next;
      });
    }
  }

  // Refresh uploaded-file metadata from DynamoDB.
  async function refreshFiles() {
    if (!isAuthenticated || !account) return;

    setFilesLoading(true);
    setFileError("");

    try {
      const items = await getFiles(instance, account);
      setFiles(items);
    } catch (error) {
      console.error("Could not refresh files:", error);
      setFileError(error.message || "Could not refresh your files.");
    } finally {
      setFilesLoading(false);
    }
  }

  // Upload a selected file to private S3 storage.
  async function handleFileUpload() {
    if (!selectedFile) {
      setFileError("Choose a file before uploading.");
      return;
    }

    if (!isAuthenticated || !account) {
      setFileError("Sign in with Microsoft before uploading files.");
      return;
    }

    setUploading(true);
    setFileError("");
    setAppMessage("");

    try {
      await uploadFile(instance, account, selectedFile);

      // Track the event only after the S3 upload succeeds.
      const dotIndex = selectedFile.name.lastIndexOf(".");
      const fileExtension =
        dotIndex >= 0
          ? selectedFile.name.slice(dotIndex + 1).toLowerCase()
          : "unknown";

      trackAnalyticsEvent("material_uploaded", {
        file_type: fileExtension,
        file_size_bytes: selectedFile.size,
      });

      const uploadedName = selectedFile.name;

      setSelectedFile(null);

      if (fileInputRef.current) {
        fileInputRef.current.value = "";
      }

      await refreshFiles();

      setAppMessage(
        `${uploadedName} was uploaded to private cloud storage. Processing has started.`
      );
      setAppMessageType("success");
    } catch (error) {
      console.error("File upload failed:", error);
      setFileError(error.message || "File upload failed.");
    } finally {
      setUploading(false);
    }
  }

  return (
    <div className="app">
      <aside className="sidebar">
        <div className="brand">
          <div className="brand-icon">S</div>
          <span>StudyVault</span>
        </div>

        <div className="workspace-label">WORKSPACE</div>

        <nav>
          <button
            type="button"
            className={`nav-item ${
              activeView === "dashboard" ? "active" : ""
            }`}
            onClick={() => setActiveView("dashboard")}
            style={navButtonStyle}
          >
            ▦ <span>Dashboard</span>
          </button>

          <button
            type="button"
            className={`nav-item ${
              activeView === "tasks" ? "active" : ""
            }`}
            onClick={() => setActiveView("tasks")}
            style={navButtonStyle}
          >
            ☷ <span>My tasks</span>
          </button>

          <button
            type="button"
            className={`nav-item ${
              activeView === "materials" ? "active" : ""
            }`}
            onClick={() => setActiveView("materials")}
            style={navButtonStyle}
          >
            ▤ <span>Study materials</span>
          </button>
        </nav>

        <div className="sidebar-bottom">
          <div className="avatar">
            {isAuthenticated
              ? (
                  account?.name || account?.username || "S"
                ).charAt(0).toUpperCase()
              : "Y"}
          </div>

          <div>
            <strong>
              {isAuthenticated
                ? account?.name ||
                  account?.username ||
                  "Signed-in user"
                : "Student"}
            </strong>

            <small>
              {isAuthenticated
                ? "Microsoft account"
                : "Personal workspace"}
            </small>
          </div>
        </div>
      </aside>

      <main className="main-content">
        <header className="topbar">
          <span className="breadcrumb">
            Workspace / {
              activeView === "dashboard"
                ? "Dashboard"
                : activeView === "tasks"
                  ? "My tasks"
                  : "Study materials"
            }
          </span>

          {isAuthenticated ? (
            <button
              className="profile-button"
              type="button"
              onClick={signOut}
              disabled={authAction !== null}
            >
              {authAction === "signOut"
                ? "Signing out..."
                : "Sign out ↗"}
            </button>
          ) : (
            <button
              className="profile-button"
              type="button"
              onClick={signIn}
              disabled={authAction !== null}
            >
              {authAction === "signIn"
                ? "Signing in..."
                : "Sign in with Microsoft ↗"}
            </button>
          )}
        </header>

        {authMessage && (
          <div
            role="status"
            aria-live="polite"
            style={{ padding: "10px 20px", fontSize: "13px" }}
          >
            {authMessage}
          </div>
        )}

        {appMessage && (
          <div
            role="status"
            aria-live="polite"
            style={{
              padding: "10px 20px",
              fontSize: "13px",
              color:
                appMessageType === "error" ? "#b42318" : "#067647",
            }}
          >
            {appMessage}
          </div>
        )}

        {/* DASHBOARD */}
        {activeView === "dashboard" && (
          <>
            <section className="welcome">
              <div>
                <p className="eyebrow">
                  YOUR PERSONAL STUDY SPACE
                </p>

                <h1>
                  {isAuthenticated && account?.name
                    ? `Good to see you, ${account.name.split(" ")[0]}.`
                    : "Good to see you."}
                </h1>

                <p className="subtitle">
                  Keep your learning organized and make progress every day.
                </p>
              </div>

              <div className="date-label">
                {new Date().toLocaleDateString(undefined, {
                  weekday: "long",
                  month: "long",
                  day: "numeric",
                })}
              </div>
            </section>

            <section className="stats">
              <div className="stat-card">
                <span className="stat-label">Total tasks</span>
                <strong>{tasks.length}</strong>
                <span className="stat-note">In your workspace</span>
              </div>

              <div className="stat-card">
                <span className="stat-label">Pending</span>
                <strong>{pending}</strong>
                <span className="stat-note">Waiting for you</span>
              </div>

              <div className="stat-card">
                <span className="stat-label">Completed</span>
                <strong>{completed}</strong>
                <span className="stat-note">Nice progress</span>
              </div>
            </section>

            <div className="content-grid">
              <section className="panel tasks-panel">
                <div className="panel-heading">
                  <div>
                    <h2>My tasks</h2>
                    <p>Keep track of your study priorities.</p>
                  </div>

                  <span className="count">
                    {pending} remaining
                  </span>
                </div>

                <p className="subtitle">
                  {tasksLoading
                    ? "Loading your tasks..."
                    : `${tasks.length} tasks in your workspace.`}
                </p>

                <button
                  type="button"
                  className="profile-button"
                  onClick={() => setActiveView("tasks")}
                >
                  Manage tasks →
                </button>
              </section>

              <section className="panel materials-panel">
                <div className="panel-heading">
                  <div>
                    <h2>Study materials</h2>
                    <p>Your files in private cloud storage.</p>
                  </div>

                  <span className="folder-icon">▤</span>
                </div>

                <p className="subtitle">
                  {filesLoading
                    ? "Loading your materials..."
                    : `${files.length} uploaded materials.`}
                </p>

                <button
                  type="button"
                  className="profile-button"
                  onClick={() => setActiveView("materials")}
                >
                  View materials →
                </button>
              </section>
            </div>
          </>
        )}

        {/* MY TASKS */}
        {activeView === "tasks" && (
          <section className="panel tasks-panel">
            <div className="panel-heading">
              <div>
                <p className="eyebrow">STAY ORGANIZED</p>
                <h2>My tasks</h2>
                <p>Manage your study priorities.</p>
              </div>

              <span className="count">
                {isAuthenticated
                  ? `${pending} remaining`
                  : "Sign in to sync"}
              </span>
            </div>

            <form className="task-form" onSubmit={addTask}>
              <input
                value={newTask}
                onChange={(event) =>
                  setNewTask(event.target.value)
                }
                placeholder="What do you need to study?"
                aria-label="New task"
                disabled={!isAuthenticated || taskSaving}
              />

              <select
                value={subject}
                onChange={(event) =>
                  setSubject(event.target.value)
                }
                disabled={!isAuthenticated || taskSaving}
              >
                <option>General</option>
                <option>Cloud Computing</option>
                <option>Deep Learning</option>
                <option>Optimization</option>
                <option>Software Engineering</option>
              </select>

              <button
                type="submit"
                disabled={
                  !isAuthenticated ||
                  taskSaving ||
                  !newTask.trim()
                }
              >
                {taskSaving ? "Saving..." : "Add task"}
              </button>
            </form>

            {taskError && (
              <p role="alert" className="error-message">
                {taskError}
              </p>
            )}

            <div className="task-list">
              {!isAuthenticated && (
                <p className="empty-state">
                  Sign in with Microsoft to access your cloud tasks.
                </p>
              )}

              {isAuthenticated && tasksLoading && (
                <p className="empty-state">
                  Loading your tasks from AWS...
                </p>
              )}

              {isAuthenticated &&
                !tasksLoading &&
                tasks.map((task) => (
                  <div
                    className={`task-row ${
                      task.done ? "is-done" : ""
                    }`}
                    key={task.id}
                  >
                    <input
                      type="checkbox"
                      checked={task.done}
                      disabled={busyTaskIds.has(task.id)}
                      onChange={() => toggleTask(task.id)}
                      aria-label={`Mark ${task.title} as ${
                        task.done ? "pending" : "complete"
                      }`}
                    />

                    <div className="task-info">
                      <span className="task-title">
                        {task.title}
                      </span>

                      <span className="task-subject">
                        {task.subject}
                      </span>
                    </div>

                    <button
                      className="delete-button"
                      onClick={() => removeTask(task.id)}
                      disabled={busyTaskIds.has(task.id)}
                      aria-label={`Delete ${task.title}`}
                      type="button"
                    >
                      ×
                    </button>
                  </div>
                ))}

              {isAuthenticated &&
                !tasksLoading &&
                tasks.length === 0 &&
                !taskError && (
                  <p className="empty-state">
                    No tasks yet. Add your first study task above.
                  </p>
                )}
            </div>
          </section>
        )}

        {/* STUDY MATERIALS */}
        {activeView === "materials" && (
          <section className="panel materials-panel">
            <div className="panel-heading">
              <div>
                <p className="eyebrow">YOUR PRIVATE LIBRARY</p>
                <h2>Study materials</h2>
                <p>Upload and manage your study documents.</p>
              </div>

              <span className="folder-icon">▤</span>
            </div>

            <label className="upload-area">
              <span className="upload-icon">↑</span>

              <strong>Choose a file to upload</strong>

              <span>
                PDF, TXT, DOCX or PPTX · Maximum 20 MB
              </span>

              <input
                ref={fileInputRef}
                type="file"
                accept=".pdf,.txt,.docx,.pptx"
                disabled={!isAuthenticated || uploading}
                onChange={(event) =>
                  setSelectedFile(
                    event.target.files?.[0] ?? null
                  )
                }
              />
            </label>

            {selectedFile && (
              <div className="selected-file">
                <span>▤</span>

                <div>
                  <strong>{selectedFile.name}</strong>

                  <small>
                    {formatFileSize(selectedFile.size)}
                    {" · "}Ready to upload
                  </small>
                </div>
              </div>
            )}

            <button
              className="profile-button"
              type="button"
              onClick={handleFileUpload}
              disabled={
                !isAuthenticated ||
                !selectedFile ||
                uploading
              }
              style={{
                width: "100%",
                marginTop: "12px",
              }}
            >
              {uploading ? "Uploading..." : "Upload to cloud"}
            </button>

            {fileError && (
              <p role="alert" className="error-message">
                {fileError}
              </p>
            )}

            <div className="materials-list-heading">
              <strong>Uploaded materials</strong>

              <button
                type="button"
                className="delete-button"
                onClick={refreshFiles}
                disabled={!isAuthenticated || filesLoading}
                style={{
                  fontSize: "12px",
                  width: "auto",
                  padding: "4px 8px",
                }}
              >
                {filesLoading ? "Refreshing..." : "Refresh"}
              </button>
            </div>

            {!isAuthenticated && (
              <p className="empty-state">
                Sign in to view your uploaded materials.
              </p>
            )}

            {isAuthenticated && filesLoading && (
              <p className="empty-state">
                Loading your materials...
              </p>
            )}

            {isAuthenticated &&
              !filesLoading &&
              files.map((file) => (
                <div
                  className="selected-file"
                  key={file.fileId}
                >
                  <span>▤</span>

                  <div>
                    <strong>{file.filename}</strong>

                    <small>
                      {(file.status || "UPLOADING").toLowerCase()}
                      {file.fileSize
                        ? ` · ${formatFileSize(file.fileSize)}`
                        : ""}
                    </small>
                  </div>
                </div>
              ))}

            {isAuthenticated &&
              !filesLoading &&
              files.length === 0 &&
              !fileError && (
                <p className="empty-state">
                  No uploaded materials yet.
                </p>
              )}

            <div className="security-note">
              <span>◈</span>

              <p>
                <strong>Private by design</strong>
                <br />
                Your materials are stored in private S3 cloud
                storage. An event-triggered Lambda function
                verifies their integrity and updates their
                processing status.
              </p>
            </div>
          </section>
        )}

        <footer>
          StudyVault · Multicloud Study Planner
          <span>Built for organized learning.</span>
        </footer>
      </main>
    </div>
  );
}

export default App;
