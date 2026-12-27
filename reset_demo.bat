@echo off
:: Puts every table back to how it was just before the demo video started.
:: run_detector.bat does this by itself; use this if its window was closed.
:: The backend must be running. Bookings are kept.
curl -s -f -X POST "http://localhost:3000/api/occupancy/reset?restaurantId=e421279f-e321-4077-b603-9726798e7cc4"
if errorlevel 1 (
  echo.
  echo [X] Reset failed. Is the backend running? Start it with start_services.bat
) else (
  echo.
  echo [OK] Tables are back to how they were before the video.
)
if not "%~1"=="/nopause" pause
