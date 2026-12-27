@echo off
setlocal
cd /d "%~dp0"

echo ========================================================
echo  SitCheck - starting the Spring Boot backend + detector
echo ========================================================
echo.

if not exist "backend-springboot\application-local.yml" (
  echo [X] backend-springboot\application-local.yml is missing.
  echo     Copy application-local.yml.example to application-local.yml
  echo     and paste your Supabase SERVICE ROLE key into it.
  pause
  exit /b 1
)

findstr /r /c:"^ *key:.*PASTE_YOUR_SERVICE_ROLE_KEY_HERE" /c:"^ *key:.*your-supabase-SERVICE-ROLE-key" "backend-springboot\application-local.yml" >nul
if not errorlevel 1 (
  echo [X] backend-springboot\application-local.yml still has the placeholder key.
  echo     Supabase Dashboard -^> Project Settings -^> API -^> service_role -^> Reveal
  pause
  exit /b 1
)

if not exist "backend-springboot\target\occupancy-service.jar" (
  echo Building the backend for the first time...
  pushd backend-springboot
  call mvn -q -B clean package
  popd
)

echo Starting Spring Boot occupancy service on port 3000...
start "SitCheck Backend" /D "%~dp0backend-springboot" cmd /k "java -jar target\occupancy-service.jar"

echo Waiting for the backend to come up...
timeout /t 12 /nobreak >nul

echo Starting the YOLO detector...
start "SitCheck Detector" cmd /k "%~dp0run_detector.bat"

echo.
echo ========================================================
echo  Both services are starting in their own windows.
echo.
echo  Physical Android phone over USB? Run this once per
echo  debug session so the phone can reach the backend:
echo      adb reverse tcp:3000 tcp:3000
echo.
echo  Then, in a new terminal here:
echo      flutter run
echo ========================================================
pause
