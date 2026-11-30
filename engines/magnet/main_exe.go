//go:build moyiengineexe

package main

// 桌面联调形态：go build -tags moyiengineexe 出普通可执行文件，
// 配置从环境变量 MAGNET_ENGINE_CONFIG（JSON）读，启动结果
// （端口/令牌 JSON）打到标准输出，收到终止信号后停引擎退出。
// 只用于本机端到端联调，不进引擎包。

import (
	"encoding/json"
	"fmt"
	"os"
	"os/signal"
	"syscall"
)

func main() {
	res := startEngine(os.Getenv("MAGNET_ENGINE_CONFIG"))
	b, _ := json.Marshal(res)
	fmt.Println(string(b))
	if ok, _ := res["ok"].(bool); !ok {
		os.Exit(1)
	}
	ch := make(chan os.Signal, 1)
	signal.Notify(ch, syscall.SIGTERM, syscall.SIGINT)
	<-ch
	EngineStop()
}
