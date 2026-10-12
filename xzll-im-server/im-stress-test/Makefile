.PHONY: proto build build-linux test tidy clean

proto:
	PATH="$$PATH:$$HOME/go/bin" protoc --go_out=./internal/proto --go_opt=paths=source_relative \
		--go_opt=Mmessage_service.proto=im-stress-test/internal/proto \
		-I./proto ./proto/message_service.proto

tidy:
	go mod tidy

test:
	go test ./...

build:
	go build -o bin/im-stress-test .

build-linux:
	GOOS=linux GOARCH=amd64 go build -o bin/im-stress-test-linux-amd64 .

clean:
	rm -rf bin/
