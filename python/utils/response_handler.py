from typing import Any, Dict, Optional
import fastapi  # pyright: ignore[reportMissingImports]
import pydantic  # pyright: ignore[reportMissingImports]

app = fastapi.FastAPI()


# Hata detayları için model
class ErrorDetail(pydantic.BaseModel):
  code: str = "INTERNAL_ERROR"
  details: Any = None


# Standart yanıt modeli (Opsiyonel ama dokümantasyon için harikadır)
class StandardResponse(pydantic.BaseModel):
  success: bool = True
  data: Any = None
  message: str = ""
  error: Optional[ErrorDetail] = None


# JavaScript'teki sendResponse fonksiyonunun Python karşılığı
def send_response(
    response: fastapi.Response,
    status_code: int = 200,
    success: bool = True,
    data: Any = None,
    message: str = "",
    error: Any = None,
):
  response.status_code = status_code

  # Hata objesini yapılandırma
  error_data = None
  if error:
    if isinstance(error, Exception):
      error_data = {
          "code": getattr(error, "code", "INTERNAL_ERROR"),
          "details": str(error),
      }
    elif isinstance(error, dict):
      error_data = {
          "code": error.get("code", "INTERNAL_ERROR"),
          "details": error.get("message", error.get("details")),
      }
    else:
      error_data = {"code": "INTERNAL_ERROR", "details": str(error)}

  return {
      "success": success,
      "data": data,
      "message": message,
      "error": error_data,
  }


# Örnek Kullanım (Endpoint)
@app.get("/api/test")
def test_route(response: fastapi.Response):
  # Başarılı yanıt örneği
  return send_response(
      response, status_code=200, success=True, data={"id": 1, "name": "Test"}
  )


@app.get("/api/error")
def error_route(response: fastapi.Response):
  # Hatalı yanıt örneği
  try:
    raise ValueError("Geçersiz işlem")
  except Exception as e:
    return send_response(
        response,
        status_code=400,
        success=False,
        message="İşlem başarısız",
        error=e,
    )