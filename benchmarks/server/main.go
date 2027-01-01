// Command server is the target for benchmarks/compare.py. It records when each request arrives,
// so the comparison can check what a tool sent without trusting the tool's own report.
package main

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"io"
	"log"
	"math/big"
	"net"
	"net/http"
	"sync"
	"sync/atomic"
	"time"
)

const (
	plainAddress = "127.0.0.1:18967"
	tlsAddress   = "127.0.0.1:18968"
	slowDelay    = 5 * time.Millisecond
)

type recorder struct {
	mu          sync.Mutex
	arrivals    []int64
	statuses    map[int]int
	protocols   map[string]int
	bytesIn     int64
	connections atomic.Int64
}

type snapshot struct {
	ArrivalsNS  []int64        `json:"arrivals_ns"`
	Statuses    map[int]int    `json:"statuses"`
	Protocols   map[string]int `json:"protocols"`
	BytesIn     int64          `json:"bytes_in"`
	Connections int64          `json:"connections"`
}

func (r *recorder) add(arrival time.Time, status int, protocol string, bytesIn int64) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.arrivals = append(r.arrivals, arrival.UnixNano())
	r.statuses[status]++
	r.protocols[protocol]++
	r.bytesIn += bytesIn
}

func (r *recorder) writeSnapshot(w http.ResponseWriter, _ *http.Request) {
	r.mu.Lock()
	defer r.mu.Unlock()
	err := json.NewEncoder(w).Encode(snapshot{
		ArrivalsNS: r.arrivals, Statuses: r.statuses, Protocols: r.protocols,
		BytesIn: r.bytesIn, Connections: r.connections.Load(),
	})
	if err != nil {
		log.Print(err)
	}
}

// measured replies like a small API. On /mixed, one request in ten waits and one in ten fails.
func (r *recorder) measured(ordinal *atomic.Int64) http.HandlerFunc {
	return func(w http.ResponseWriter, request *http.Request) {
		arrival := time.Now()
		received, err := io.Copy(io.Discard, request.Body)
		if err != nil {
			return
		}
		status := http.StatusOK
		if request.URL.Path == "/mixed" {
			switch ordinal.Add(1) % 10 {
			case 3:
				status = http.StatusServiceUnavailable
			case 7:
				time.Sleep(slowDelay)
			}
		}
		r.add(arrival, status, request.Proto, received)
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(status)
		_, _ = io.WriteString(w, `{"status":"ok"}`)
	}
}

func selfSigned() (tls.Certificate, error) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return tls.Certificate{}, err
	}
	template := &x509.Certificate{
		SerialNumber: big.NewInt(1),
		NotAfter:     time.Now().Add(time.Hour),
		IPAddresses:  []net.IP{net.IPv4(127, 0, 0, 1)},
	}
	der, err := x509.CreateCertificate(rand.Reader, template, template, &key.PublicKey, key)
	if err != nil {
		return tls.Certificate{}, err
	}
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}, nil
}

func newServer(handler http.Handler, record *recorder) *http.Server {
	return &http.Server{
		Handler:           handler,
		ReadHeaderTimeout: 5 * time.Second,
		ErrorLog:          log.New(io.Discard, "", 0),
		ConnState: func(_ net.Conn, state http.ConnState) {
			if state == http.StateNew {
				record.connections.Add(1)
			}
		},
	}
}

func main() {
	certificate, err := selfSigned()
	if err != nil {
		log.Fatal(err)
	}
	record := &recorder{arrivals: []int64{}, statuses: map[int]int{}, protocols: map[string]int{}}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /snapshot", record.writeSnapshot)
	mux.HandleFunc("GET /ready", func(http.ResponseWriter, *http.Request) {})
	mux.HandleFunc("/", record.measured(&atomic.Int64{}))

	plain, err := net.Listen("tcp", plainAddress)
	if err != nil {
		log.Fatal(err)
	}
	encrypted, err := net.Listen("tcp", tlsAddress)
	if err != nil {
		log.Fatal(err)
	}
	secure := newServer(mux, record)
	secure.TLSConfig = &tls.Config{Certificates: []tls.Certificate{certificate}}
	go func() { log.Fatal(secure.ServeTLS(encrypted, "", "")) }()
	log.Fatal(newServer(mux, record).Serve(plain))
}
