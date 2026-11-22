# ============================================================
# Stage 1: Build C# .NET Application
# ============================================================
FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src

# Sao chép các tệp tin cấu hình và restore dependencies
COPY ["DACS.csproj", "./"]
RUN dotnet restore "DACS.csproj"

# Sao chép toàn bộ mã nguồn và biên dịch dự án
COPY . .
RUN dotnet publish "DACS.csproj" -c Release -o /app/publish /p:UseAppHost=false

# ============================================================
# Stage 2: Runtime (.NET 10.0)
# AI (phân loại + tóm tắt) chạy trên máy bằng ai/ và ghi kết quả vào CSDL;
# bản triển khai chỉ hiển thị kết quả đã lưu nên không cần Python trong image.
# ============================================================
FROM mcr.microsoft.com/dotnet/aspnet:10.0-noble AS final
WORKDIR /app
EXPOSE 8080
EXPOSE 8081

# Cấu hình ASP.NET Core lắng nghe cổng 8080 (cổng mặc định trên Render/Railway)
ENV ASPNETCORE_URLS=http://+:8080
# Không có dịch vụ AI bên cạnh: tắt hàng đợi gọi AI
ENV Ai__ServiceUrl=""

# Sao chép kết quả build từ Stage 1
COPY --from=build /app/publish .

# CA công khai của Supabase, dùng cho SSL Mode=VerifyFull trong chuỗi kết nối
COPY certs/prod-ca-2021.crt ./certs/

ENTRYPOINT ["dotnet", "DACS.dll"]
