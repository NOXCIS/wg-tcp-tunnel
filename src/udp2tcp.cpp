// wg-tcp-tunnel - udp2tcp.cpp
// SPDX-FileCopyrightText: 2023-2025 Arkadiusz Bokowy and contributors
// SPDX-License-Identifier: MIT

#include "udp2tcp.h"

#include <array>
#include <chrono>
#include <functional>
#include <memory>
#include <regex>
#include <stdexcept>
#include <string>

#include <boost/asio.hpp>
#include <boost/log/trivial.hpp>

#include "utils.hpp"

namespace wg::tunnel {

namespace asio = boost::asio;
#if ENABLE_WEBSOCKET
namespace beast = boost::beast;
namespace ws = beast::websocket;
#endif
using namespace std::placeholders;
#define LOG(lvl) BOOST_LOG_TRIVIAL(lvl) << "udp2tcp::"

auto udp2tcp::run(utils::transport transport) -> void {
	m_ep_tcp_dest_cache = asio::ip::tcp::endpoint();
	LOG(info) << "run: " << utils::to_string(m_ep_udp_acc) << " >> "
	          << utils::to_string(m_ep_tcp_dest_cache);
	m_transport = transport;
	
	// Configure UDP socket receive buffer to handle high packet rates
	// Default is often ~200KB, increase to 1MB to reduce packet drops
	try {
		asio::socket_base::receive_buffer_size option(1024 * 1024); // 1MB
		m_socket_udp_acc.set_option(option);
		LOG(debug) << "UDP receive buffer set to 1MB";
	} catch (const std::exception & e) {
		LOG(warning) << "Failed to set UDP receive buffer size: " << e.what();
	}
	
#if ENABLE_WEBSOCKET
	// Ensure that the WebSocket stream will be binary
	m_ws.binary(true);
#endif
	do_send();
}

auto udp2tcp::to_string(bool verbose) -> std::string {
	std::string str = utils::to_string(m_ep_udp_sender);
	if (verbose)
		str += " -> " + utils::to_string(m_ep_udp_acc);
	str += " >> ";
	if (verbose)
		str += utils::to_string(m_socket_tcp_dest.local_endpoint()) + " -> ";
	str += utils::to_string(m_socket_tcp_dest.remote_endpoint());
	return str;
}

auto udp2tcp::do_connect() -> void {
	try {
		m_ep_tcp_dest_cache = m_ep_tcp_dest_provider.tcp_dest_ep();
		// Ensure the socket is in a clean state before connecting
		if (m_socket_tcp_dest.is_open()) {
			m_socket_tcp_dest.close();
		}
		// Open the socket with the correct protocol family
		m_socket_tcp_dest.open(m_ep_tcp_dest_cache.protocol());
		LOG(debug) << "connect: Connecting to " << utils::to_string(m_ep_tcp_dest_cache);
		m_socket_tcp_dest.async_connect(m_ep_tcp_dest_cache,
		                                [this](const auto & ec) { do_connect_handler(ec); });
	} catch (const std::exception & e) {
		LOG(error) << "connect: Get destination TCP endpoint: " << e.what();
		// Handle next UDP packet
		do_send();
	}
}

auto udp2tcp::do_connect_handler(const boost::system::error_code & ec) -> void {

	if (ec) {
		LOG(error) << "connect [" << utils::to_string(m_ep_tcp_dest_cache)
		           << "]: " << ec.message();
		m_socket_tcp_dest.close();
		// Handle next UDP packet
		do_send();
		return;
	}

	LOG(debug) << "connect: Connected: peer=" << utils::to_string(m_ep_tcp_dest_cache);

	if (m_tcp_keep_alive_idle_time > 0) {
		LOG(debug) << "tcp-keepalive [" << utils::to_string(m_socket_tcp_dest.remote_endpoint())
		           << "]: idle=" << m_tcp_keep_alive_idle_time;
		utils::socket_set_keep_alive_idle(m_socket_tcp_dest, m_tcp_keep_alive_idle_time);
		m_socket_tcp_dest.set_option(asio::socket_base::keep_alive(true));
		m_socket_tcp_dest.set_option(asio::socket_base::linger(true, 0));
	}

#if ENABLE_WEBSOCKET
	if (m_transport == utils::transport::websocket) {
		// Set suggested timeout settings for the websocket client
		m_ws.set_option(ws::stream_base::timeout::suggested(beast::role_type::client));
		// Modify the client handshake request headers
		m_ws.set_option(ws::stream_base::decorator([&](ws::request_type & req) {
			for (const auto & [key, value] : m_ws_headers)
				req.set(key, value);
		}));
		LOG(debug) << "connect: Handshake: peer=" << utils::to_string(m_ep_tcp_dest_cache);
		// Perform WebSocket handshake asynchronously. In order to override the hard-coded "Host"
		// header, user needs to provide the "Host" header via ws_headers() method.
		m_ws.async_handshake("example.com", "/",
		                     [this](const auto & ec) { do_ws_handshake_handler(ec); });
		return;
	}
#endif

	// Start handling application-level keep-alive
	do_app_keep_alive_init();
	// Start handling TCP packets
	do_recv_init();

	// Send UDP packet which was waiting for TCP connection
	// Next UDP packet will be received after this send completes
	m_tcp_send_in_progress = true;
	do_send_buffer();
}

#if ENABLE_WEBSOCKET
auto udp2tcp::do_ws_handshake_handler(const boost::system::error_code & ec) -> void {
	if (ec) {
		LOG(error) << "ws-handshake [" << utils::to_string(m_ep_tcp_dest_cache)
		           << "]: " << ec.message();
		m_socket_tcp_dest.close();
		// Handle next UDP packet - will trigger reconnect
	do_send();
		return;
	}

	LOG(debug) << "ws-handshake: Completed: peer=" << utils::to_string(m_ep_tcp_dest_cache);

	// Start handling application-level keep-alive
	do_app_keep_alive_init();
	// Start handling TCP packets
	do_recv_init();

	// Send UDP packet which was waiting for TCP connection
	// Next UDP packet will be received after this send completes
	m_tcp_send_in_progress = true;
	do_send_buffer();
}
#endif

auto udp2tcp::do_app_keep_alive_init() -> void {
	do_app_keep_alive(true);
}

auto udp2tcp::do_app_keep_alive(bool init) -> void {

	// This call is a no-op if keep-alive is disabled
	if (m_app_keep_alive_idle_time == 0)
		return;

	auto time = std::chrono::seconds(m_app_keep_alive_idle_time);
	// Set or update timer and check whether the previous handler was cancelled
	if (m_app_keep_alive_timer.expires_after(time) == 0 && !init)
		return;

	LOG(trace) << "app-keepalive [" << to_string() << "]: idle=" << m_app_keep_alive_idle_time;
	m_app_keep_alive_timer.async_wait([this](const auto & ec) { do_app_keep_alive_handler(ec); });
}

auto udp2tcp::do_app_keep_alive_handler(const boost::system::error_code & ec) -> void {

	if (ec) {
		if (ec == asio::error::operation_aborted)
			return;
		LOG(error) << "app-keepalive [" << to_string() << "]: " << ec.message();
		return;
	}

	if (!m_socket_tcp_dest.is_open())
		return;

	// Don't send keepalive if a data send is in progress (shared buffer)
	if (m_tcp_send_in_progress) {
		// Reschedule keepalive
		do_app_keep_alive_init();
		return;
	}

	LOG(debug) << "app-keepalive [" << to_string() << "]: Sending keep-alive packet";

	// Send a control packet asynchronously
	m_tcp_send_in_progress = true;
	m_tcp_send_header = utils::ip::udp::header(m_ep_udp_sender.port(), m_ep_udp_acc.port(), 0);
	asio::async_write(m_socket_tcp_dest, asio::buffer(&m_tcp_send_header, sizeof(m_tcp_send_header)),
	                  [this](const auto & ec, size_t length) { do_keepalive_send_handler(ec, length); });
}

auto udp2tcp::do_keepalive_send_handler(const boost::system::error_code & ec, size_t length) -> void {
	m_tcp_send_in_progress = false;

	if (ec) {
		if (ec == asio::error::operation_aborted)
			return;
		LOG(error) << "keepalive-send [" << to_string() << "]: " << ec.message();
		// Connection failed - close socket so next UDP packet triggers reconnect
		m_app_keep_alive_timer.cancel();
		m_socket_tcp_dest.close();
		// Resume UDP receiving
		do_send();
		return;
	}

	LOG(trace) << "keepalive-send [" << to_string() << "]: len=" << length;

	// Initialize next keep-alive timer
	do_app_keep_alive_init();

	// Resume UDP receiving (in case it was waiting)
	do_send();
}

auto udp2tcp::do_send() -> void {
	// Allow overlapping receives - async operations are thread-safe
	// This allows multiple UDP packets to be queued for TCP send
	m_socket_udp_acc.async_receive_from(
	    asio::buffer(m_buffer_send), m_ep_udp_sender,
	    [this](const auto & ec, size_t length) { do_send_handler(ec, length); });
}

auto udp2tcp::do_send_buffer() -> void {
	LOG(trace) << "send [" << to_string(true) << "]: len=" << m_buffer_send_length;
	switch (m_transport) {
	case utils::transport::raw: {
		// Send payload with attached UDP header asynchronously
		m_tcp_send_header = utils::ip::udp::header(m_ep_udp_sender.port(), m_ep_udp_acc.port(),
		                              static_cast<uint16_t>(m_buffer_send_length));
		const std::array<asio::const_buffer, 2> iovec{ asio::buffer(&m_tcp_send_header, sizeof(m_tcp_send_header)),
			                                           asio::buffer(m_buffer_send,
			                                                        m_buffer_send_length) };
		asio::async_write(m_socket_tcp_dest, iovec,
		                  [this](const auto & ec, size_t length) { do_send_buffer_handler(ec, length); });
	} break;
#if ENABLE_WEBSOCKET
	case utils::transport::websocket:
		m_ws.async_write(asio::buffer(m_buffer_send, m_buffer_send_length),
		                 [this](const auto & ec, size_t length) { do_send_buffer_handler(ec, length); });
		break;
#endif
	}
}

auto udp2tcp::do_send_buffer_handler(const boost::system::error_code & ec, size_t length) -> void {
	m_tcp_send_in_progress = false;

	if (ec) {
		if (ec == asio::error::operation_aborted)
			return;
		LOG(error) << "send-buffer [" << to_string() << "]: " << ec.message();
		// Connection failed - close socket so next UDP packet triggers reconnect
		m_app_keep_alive_timer.cancel();
		m_socket_tcp_dest.close();
	} else {
		LOG(trace) << "send-buffer [" << to_string() << "]: sent " << length << " bytes";
		do_app_keep_alive();
	}

	// Handle next UDP packet
	do_send();
}

auto udp2tcp::do_send_handler(const boost::system::error_code & ec, size_t length) -> void {

	if (ec) {
		LOG(error) << "send [" << to_string() << "]: " << ec.message();
		// Try to recover from error
		do_send();
		return;
	}

	// Save the length of the payload
	m_buffer_send_length = length;

	if (!m_socket_tcp_dest.is_open()) {
		do_connect();
		return;
	}

	// Start async send - next UDP packet will be received after send completes
	m_tcp_send_in_progress = true;
	do_send_buffer();
}

auto udp2tcp::do_recv_init() -> void {
	switch (m_transport) {
	case utils::transport::raw:
		do_recv(sizeof(utils::ip::udp::header), true);
		break;
#if ENABLE_WEBSOCKET
	case utils::transport::websocket:
		do_ws_recv();
		break;
#endif
	}
}

auto udp2tcp::do_recv(std::size_t rlen, bool ctrl) -> void {
	m_buffer_recv.consume(m_buffer_recv.size()); // Clear any previous data
	asio::async_read(
	    m_socket_tcp_dest, m_buffer_recv, asio::transfer_exactly(rlen),
	    [this, ctrl](const auto & ec, size_t length) { do_recv_handler(ec, length, ctrl); });
}

auto udp2tcp::do_recv_handler(const boost::system::error_code & ec, size_t length, bool ctrl)
    -> void {

	if (ec) {
		if (ec == asio::error::operation_aborted)
			return;
		if (ec == asio::error::eof || ec == asio::error::connection_reset) {
			LOG(debug) << "recv: Connection closed: peer="
			           << utils::to_string(m_ep_tcp_dest_cache);
			m_ep_tcp_dest_cache = asio::ip::tcp::endpoint();
			m_app_keep_alive_timer.cancel();
			m_tcp_send_in_progress = false;
			m_socket_tcp_dest.close();
			// Ensure UDP receiver continues - next packet will trigger reconnect
			do_send();
			return;
		}
		LOG(error) << "recv [" << to_string() << "]: " << ec.message();
		// Try to recover from error
		do_recv_init();
		return;
	}

	LOG(trace) << "recv [" << to_string(true) << "]: len=" << length;

	if (ctrl) {
		auto header =
		    reinterpret_cast<const utils::ip::udp::header *>(m_buffer_recv.data().data());
		if (!header->valid()) {
			LOG(warning) << "recv [" << to_string() << "]: Invalid UDP header";
			// Handle next TCP packet
			do_recv_init();
			return;
		}
		// Check if the packet is a control packet
		if (header->m_length == 0) {
			// Handle next TCP packet
			do_recv_init();
			return;
		}
		// Handle UDP packet payload
		do_recv(header->m_length);
		return;
	}

	if (m_ep_udp_sender.port() != 0) {
		// Copy data to persistent buffer for async send
		auto data = m_buffer_recv.data();
		m_buffer_udp_send_length = asio::buffer_size(data);
		asio::buffer_copy(asio::buffer(m_buffer_udp_send), data);
		m_socket_udp_acc.async_send_to(
		    asio::buffer(m_buffer_udp_send, m_buffer_udp_send_length), m_ep_udp_sender,
		    [this](const auto & ec, size_t length) { do_udp_send_handler(ec, length); });
		return;
	}

	// Handle next TCP packet
	do_recv_init();
}

auto udp2tcp::do_udp_send_handler(const boost::system::error_code & ec, size_t length) -> void {
	if (ec) {
		if (ec == asio::error::operation_aborted)
			return;
		LOG(error) << "udp-send [" << utils::to_string(m_ep_udp_sender) << "]: " << ec.message();
	} else {
		LOG(trace) << "udp-send [" << utils::to_string(m_ep_udp_sender) << "]: len=" << length;
		do_app_keep_alive();
	}

	// Handle next TCP packet
	do_recv_init();
}

#if ENABLE_WEBSOCKET

auto udp2tcp::do_ws_recv() -> void {
	m_ws_buffer_recv.clear();
	m_ws.async_read(m_ws_buffer_recv,
	                [this](const auto & ec, size_t length) { do_ws_recv_handler(ec, length); });
}

auto udp2tcp::do_ws_recv_handler(const boost::system::error_code & ec, size_t length) -> void {

	if (ec) {
		if (ec == asio::error::operation_aborted)
			return;
		if (ec == asio::error::eof || ec == asio::error::connection_reset) {
			LOG(debug) << "recv: Connection closed: peer="
			           << utils::to_string(m_ep_tcp_dest_cache);
			m_ep_tcp_dest_cache = asio::ip::tcp::endpoint();
			m_app_keep_alive_timer.cancel();
			m_tcp_send_in_progress = false;
			m_socket_tcp_dest.close();
			// Ensure UDP receiver continues - next packet will trigger reconnect
			do_send();
			return;
		}
		LOG(error) << "recv [" << to_string() << "]: " << ec.message();
		// Try to recover from error
		do_ws_recv();
		return;
	}

	LOG(trace) << "recv [" << to_string(true) << "]: len=" << length;

	if (m_ep_udp_sender.port() != 0) {
		// Copy data to persistent buffer for async send
		auto data = m_ws_buffer_recv.data();
		m_buffer_udp_send_length = asio::buffer_size(data);
		asio::buffer_copy(asio::buffer(m_buffer_udp_send), data);
		m_socket_udp_acc.async_send_to(
		    asio::buffer(m_buffer_udp_send, m_buffer_udp_send_length), m_ep_udp_sender,
		    [this](const auto & ec, size_t length) { do_ws_udp_send_handler(ec, length); });
		return;
	}

	// Handle next TCP packet
	do_ws_recv();
}

auto udp2tcp::do_ws_udp_send_handler(const boost::system::error_code & ec, size_t length) -> void {
	if (ec) {
		if (ec == asio::error::operation_aborted)
			return;
		LOG(error) << "udp-send [" << utils::to_string(m_ep_udp_sender) << "]: " << ec.message();
	} else {
		LOG(trace) << "udp-send [" << utils::to_string(m_ep_udp_sender) << "]: len=" << length;
	}

	// Handle next TCP packet
	do_ws_recv();
}

#endif

#if ENABLE_NGROK
auto udp2tcp_dest_provider_ngrok::tcp_dest_ep() -> asio::ip::tcp::endpoint {
	if (!m_endpoint_filter_id.empty()) {
		LOG(debug) << "tcp-provider-ngrok: id=" << m_endpoint_filter_id;
		for (const auto & ep : m_client.endpoints())
			if (ep.id == m_endpoint_filter_id)
				return { ep.address(), ep.port };
		throw std::runtime_error("Endpoint '" + m_endpoint_filter_id + "' not found");
	}
	if (!m_endpoint_filter_uri.empty()) {
		LOG(debug) << "tcp-provider-ngrok: uri=" << m_endpoint_filter_uri;
		auto regex = std::regex(m_endpoint_filter_uri, std::regex::icase);
		for (const auto & ep : m_client.endpoints())
			if (std::regex_match(ep.uri(), regex))
				return { ep.address(), ep.port };
		throw std::runtime_error("Endpoint matching '" + m_endpoint_filter_uri + "' not found");
	}
	throw std::runtime_error("Endpoint filter not set");
}
#endif

}; // namespace wg::tunnel
