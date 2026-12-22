# DOCKER

Bộ Docker Compose chạy trên máy cá nhân để học và phát triển. Hiện có một stack: **CentralLog**.

| Dịch vụ | Địa chỉ | Đăng nhập |
| --- | --- | --- |
| Kibana | http://localhost:5601 | không |
| Elasticsearch | http://localhost:9200 | không |
| RabbitMQ (AMQP) | `localhost:5672` | theo `.env` |
| RabbitMQ (trang quản trị) | http://localhost:15672 | theo `.env` |

Logstash đọc các tệp `CentralLog/logs/*.log` rồi ghi vào data stream `logs-app-dev` của Elasticsearch. RabbitMQ chạy độc lập cho ứng dụng của bạn, Logstash không đọc từ đó.

## Chạy

Cần Docker Compose v2 và khoảng 5 GB RAM trống.

```sh
cd CentralLog
cp .env.example .env   # rồi điền RABBITMQ_USER và RABBITMQ_PASSWORD
docker compose up -d --wait
```

Thử với log mẫu:

```sh
cp samples/debug.log logs/
curl 'http://localhost:9200/logs-app-dev/_search?pretty'
```

Trong Kibana, mở **Discover** và tạo data view với index pattern `logs-app-*`, trường thời gian `@timestamp`. Log mẫu có ngày 13/07/2022, nên hãy chỉnh khoảng thời gian cho đúng.

Dừng stack bằng `docker compose down`. Dữ liệu vẫn được giữ; thêm `-v` thì dữ liệu bị xoá hẳn.

## Đưa log của bạn vào

Cho ứng dụng ghi vào `CentralLog/logs/`, theo dạng:

```
2022-07-13 00:02:49,612 DEBUG HelloController:15 - A Debug message
```

- Dòng không bắt đầu bằng thời gian (stack trace) được gộp vào sự kiện phía trên.
- Dòng khác dạng vẫn được lưu, kèm nhãn `_grokparsefailure`. Sửa mẫu trong `logstash/pipeline/logstash.conf` nếu log của bạn khác.
- Đổi múi giờ của log bằng `LOG_TIMEZONE` trong `.env`.
- Trên Linux, tệp log cần cho mọi người đọc được (`chmod a+r`), vì Logstash chạy bằng user 1000.

## Thời hạn giữ log

Mặc định log được giữ mãi. Để tự xoá log cũ hơn khoảng 14 ngày, chạy sau khi đã có log:

```sh
es=http://localhost:9200
json='Content-Type: application/json'
curl -X PUT "$es/_component_template/logs@custom" -H "$json" \
  -d '{"template": {"settings": {"index.lifecycle.prefer_ilm": false}}}'
curl -X PUT "$es/logs-app-dev/_settings" -H "$json" \
  -d '{"index.lifecycle.prefer_ilm": false}'
curl -X PUT "$es/_data_stream/logs-app-dev/_lifecycle" -H "$json" \
  -d '{"data_retention": "14d"}'
```

## Sao lưu

```sh
docker compose stop
for v in es-data logstash-data rabbitmq-data; do
  docker run --rm --entrypoint tar -v "centrallog_$v:/data:ro" -v "$PWD:/backup" \
    rabbitmq:4.4-management czf "/backup/$v.tgz" -C /data .
done
docker compose start
```

Khôi phục vào volume trống. Lệnh đầu tiên xoá dữ liệu hiện có, nên chỉ chạy khi chắc chắn bản sao lưu dùng được:

```sh
docker compose down -v
docker compose up --no-start
for v in es-data logstash-data rabbitmq-data; do
  docker run --rm --entrypoint tar -v "centrallog_$v:/data" -v "$PWD:/backup:ro" \
    rabbitmq:4.4-management xzf "/backup/$v.tgz" -C /data
done
docker compose up -d --wait
```

## Bảo mật

Elasticsearch và Kibana không có đăng nhập. Mọi cổng vì vậy chỉ mở trên `127.0.0.1`. Đừng đổi sang `0.0.0.0` hay đưa stack này lên máy chủ khi chưa bật `xpack.security`.

## Nâng cấp từ bản cũ

- Bản cũ dùng Elasticsearch 8.3.2 và lưu dữ liệu ở `CentralLog/elasticsearch/`. Bản này không đọc và cũng không xoá thư mục đó.
- Log mới nằm ở `logs-app-dev`, không còn ở index `cineflix_api`.
- Container không còn tên cố định. Dùng `docker compose logs elasticsearch` thay cho `docker logs elasticsearch`.
- Trước khi cập nhật, chạy `docker compose down` ở bản cũ để giải phóng tên và cổng.

## Kiểm thử

`CentralLog/tests/smoke.sh` dựng stack trên volume tạm và kiểm tra log, khởi động lại, RabbitMQ. Hãy dừng stack của bạn trước vì hai bên dùng chung cổng. CI chạy cùng script này.

## HÌNH ẢNH DEMO
<p align='center'>
<img src='pic/0.jpg' alt='Trang quản trị RabbitMQ'>
</p>
