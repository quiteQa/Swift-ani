#include "AniTorrentNative.h"

#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/announce_entry.hpp>
#include <libtorrent/ip_filter.hpp>
#include <libtorrent/load_torrent.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/peer_info.hpp>
#include <libtorrent/read_resume_data.hpp>
#include <libtorrent/session.hpp>
#include <libtorrent/torrent_info.hpp>
#include <libtorrent/torrent_status.hpp>
#include <libtorrent/write_resume_data.hpp>

#include <algorithm>
#include <array>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

namespace lt = libtorrent;

struct ATSession {
    explicit ATSession(lt::settings_pack settings) : session(std::move(settings)) {}
    lt::session session;
};

struct ATSource {
    lt::add_torrent_params params;
    std::string v1, v2, name;
};

struct ATTask {
    lt::torrent_handle handle;
};

struct ATFiles {
    struct File {
        std::string path;
        int32_t index;
        int64_t size, verified;
    };
    std::vector<File> files;
    size_t slots;
};

struct ATBytes {
    std::vector<char> bytes;
};

namespace {
constexpr int max_metadata_size = 16 * 1024 * 1024;
constexpr int max_resume_size = 64 * 1024 * 1024;
constexpr int max_files = 10000;
thread_local std::array<char, 512> last_error{};

template <typename T, typename Function>
T protect(T failure, Function operation) noexcept {
    last_error[0] = '\0';
    try {
        return operation();
    } catch (const std::exception& error) {
        const std::string_view message(error.what());
        const auto size = std::min(message.size(), last_error.size() - 1);
        std::copy_n(message.begin(), size, last_error.begin());
        last_error[size] = '\0';
    } catch (...) {
        constexpr char message[] = "Native BitTorrent operation failed";
        std::copy(std::begin(message), std::end(message), last_error.begin());
    }
    return failure;
}

template <typename Hash>
std::string hex(const Hash& hash) {
    constexpr std::string_view digits = "0123456789abcdef";
    std::string result;
    for (const unsigned char byte : hash) {
        result += digits[byte >> 4];
        result += digits[byte & 15];
    }
    return result;
}

bool matches(const lt::info_hash_t& expected, const lt::info_hash_t& saved) {
    return (!expected.has_v1() || expected.v1 == saved.v1)
        && (!expected.has_v2() || expected.v2 == saved.v2);
}

void validate_files(const lt::torrent_info& info) {
    const auto& layout = info.layout();
    if (layout.num_files() <= 0 || layout.num_files() > max_files || info.total_size() <= 0) {
        throw std::runtime_error("Unsupported torrent file layout");
    }
    for (const auto index : layout.file_range()) {
        if (layout.file_flags(index) & lt::file_storage::flag_symlink) {
            throw std::runtime_error("Torrent contains a symbolic link");
        }
    }
}

bool is_relative_file(std::string_view path) {
    while (!path.empty()) {
        const auto separator = path.find('/');
        const auto part = path.substr(0, separator);
        if (part.empty() || part == "." || part == ".." || part.find('\0') != std::string_view::npos) {
            return false;
        }
        if (separator == std::string_view::npos) return true;
        path.remove_prefix(separator + 1);
    }
    return false;
}

lt::address_v6 ipv6(uint64_t high, uint64_t low) {
    lt::address_v6::bytes_type bytes{};
    for (int i = 0; i < 8; ++i) {
        bytes[i] = (high >> ((7 - i) * 8)) & 255;
        bytes[i + 8] = (low >> ((7 - i) * 8)) & 255;
    }
    return lt::address_v6(bytes);
}
}

const char *at_error(void) { return last_error.data(); }

ATSession *at_session_create(void) {
    return protect<ATSession*>(nullptr, [] {
        lt::settings_pack settings;
        settings.set_int(lt::settings_pack::max_metadata_size, max_metadata_size);
        settings.set_int(lt::settings_pack::connections_limit, 200);
        settings.set_bool(lt::settings_pack::ssrf_mitigation, true);
        settings.set_bool(lt::settings_pack::validate_https_trackers, true);
        settings.set_bool(lt::settings_pack::enable_lsd, false);
        settings.set_bool(lt::settings_pack::enable_upnp, false);
        settings.set_bool(lt::settings_pack::enable_natpmp, false);
        return new ATSession(std::move(settings));
    });
}

void at_session_destroy(ATSession *session) { delete session; }

int32_t at_session_foreground(ATSession *session, int32_t foreground) {
    return protect<int32_t>(0, [&] {
        if (foreground) session->session.resume();
        else session->session.pause();
        lt::settings_pack settings;
        settings.set_bool(lt::settings_pack::enable_dht, foreground != 0);
        session->session.apply_settings(std::move(settings));
        return 1;
    });
}

int32_t at_session_filter(ATSession *session, const ATBlockedRange *ranges, size_t count) {
    return protect<int32_t>(0, [&] {
        lt::ip_filter filter;
        for (size_t i = 0; i < count; ++i) {
            const auto& range = ranges[i];
            if (range.ipv6) {
                filter.add_rule(ipv6(range.first_high, range.first_low),
                    ipv6(range.last_high, range.last_low), lt::ip_filter::blocked);
            } else {
                filter.add_rule(lt::address_v4(static_cast<uint32_t>(range.first_low)),
                    lt::address_v4(static_cast<uint32_t>(range.last_low)), lt::ip_filter::blocked);
            }
        }
        session->session.set_ip_filter(std::move(filter));
        return 1;
    });
}

ATSource *at_source_create(const char *magnet, const void *bytes, size_t size) {
    return protect<ATSource*>(nullptr, [&] {
        lt::add_torrent_params params;
        if (magnet) {
            params = lt::parse_magnet_uri(magnet);
        } else {
            if (size == 0 || size > max_metadata_size) throw std::runtime_error("Invalid torrent size");
            lt::load_torrent_limits limits;
            limits.max_buffer_size = max_metadata_size;
            limits.max_decode_depth = 64;
            params = lt::load_torrent_buffer({static_cast<const char*>(bytes), static_cast<ptrdiff_t>(size)}, limits);
            validate_files(*params.ti);
        }
        const auto hashes = params.ti ? params.ti->info_hashes() : params.info_hashes;
        if (!hashes.has_v1() && !hashes.has_v2()) throw std::runtime_error("Missing torrent info hash");
        const auto name = params.ti ? params.ti->name() : params.name;
        return new ATSource{std::move(params), hashes.has_v1() ? hex(hashes.v1) : "",
            hashes.has_v2() ? hex(hashes.v2) : "", name};
    });
}

void at_source_destroy(ATSource *source) { delete source; }
const char *at_source_hash(const ATSource *source, int32_t v2) {
    return (v2 ? source->v2 : source->v1).c_str();
}
const char *at_source_name(const ATSource *source) { return source->name.c_str(); }

ATTask *at_task_add(ATSession *session, const ATSource *source, const char *directory,
    int32_t connections, const void *resume, size_t resume_size) {
    return protect<ATTask*>(nullptr, [&] {
        auto params = source->params;
        if (resume_size > 0 && resume_size <= max_resume_size) {
            lt::error_code error;
            auto saved = lt::read_resume_data({static_cast<const char*>(resume), static_cast<ptrdiff_t>(resume_size)}, error);
            const auto expected = params.ti ? params.ti->info_hashes() : params.info_hashes;
            const auto actual = saved.ti ? saved.ti->info_hashes() : saved.info_hashes;
            if (!error && matches(expected, actual) && (!params.ti || saved.ti)) {
                if (saved.ti) validate_files(*saved.ti);
                params = std::move(saved);
            }
        }
        // Start with payload blocked until the persisted file choices have taken effect.
        params.flags |= lt::torrent_flags::paused | lt::torrent_flags::upload_mode
            | lt::torrent_flags::duplicate_is_error | lt::torrent_flags::default_dont_download;
        params.flags &= ~(lt::torrent_flags::auto_managed | lt::torrent_flags::seed_mode
            | lt::torrent_flags::stop_when_ready);
        params.save_path = directory;
        params.max_connections = std::clamp(connections, 2, 200);
        return new ATTask{session->session.add_torrent(std::move(params))};
    });
}

int32_t at_task_remove(ATSession *session, ATTask *task) {
    return protect<int32_t>(0, [&] {
        session->session.remove_torrent(task->handle);
        return 1;
    });
}

void at_task_destroy(ATTask *task) { delete task; }

int32_t at_task_run(ATTask *task, int32_t mode) {
    return protect<int32_t>(0, [&] {
        if (mode == 0) {
            task->handle.pause();
        } else {
            if (mode == 1) task->handle.set_flags(lt::torrent_flags::upload_mode);
            else task->handle.unset_flags(lt::torrent_flags::upload_mode);
            task->handle.clear_error();
            task->handle.resume();
        }
        return 1;
    });
}

int32_t at_task_status(const ATTask *task, ATStatus *result) {
    return protect<int32_t>(0, [&] {
        const auto status = task->handle.status(lt::torrent_handle::query_torrent_file);
        *result = {status.total_wanted, status.total_wanted_done, status.all_time_upload,
            status.download_payload_rate, status.upload_payload_rate, status.num_peers, status.list_peers,
            0, status.num_pieces, status.has_metadata,
            status.state == lt::torrent_status::checking_files || status.state == lt::torrent_status::checking_resume_data,
            status.is_finished, status.is_seeding};
        if (const auto info = status.torrent_file.lock()) result->pieces = info->num_pieces();
        if (status.errc) {
            const auto message = status.errc.message();
            throw std::runtime_error(message);
        }
        return 1;
    });
}

int32_t at_task_prioritize(ATTask *task, const uint8_t *priorities, size_t count) {
    return protect<int32_t>(0, [&] {
        const auto info = task->handle.torrent_file();
        if (!info || count != static_cast<size_t>(info->num_files())) {
            throw std::runtime_error("Torrent file list changed");
        }
        std::vector<lt::download_priority_t> values;
        values.reserve(count);
        for (size_t i = 0; i < count; ++i) values.emplace_back(priorities[i]);
        task->handle.set_flags(lt::torrent_flags::upload_mode);
        task->handle.prioritize_files(values);
        return 1;
    });
}

int32_t at_task_priorities_ready(const ATTask *task, const uint8_t *priorities, size_t count) {
    return protect<int32_t>(-1, [&] {
        const auto status = task->handle.status(lt::torrent_handle::query_torrent_file);
        if (status.state == lt::torrent_status::checking_files || status.state == lt::torrent_status::checking_resume_data) return 0;
        // A verified full seed already has every file, and libtorrent keeps its priorities fixed.
        if (status.is_seeding) return 1;
        const auto info = status.torrent_file.lock();
        const auto values = task->handle.get_file_priorities();
        if (!info) return 0;
        for (size_t i = 0; i < count; ++i) {
            if (info->layout().pad_file_at(lt::file_index_t(static_cast<int>(i)))) continue;
            const auto value = i < values.size() ? static_cast<uint8_t>(values[i]) : 4;
            if (value != priorities[i]) return 0;
        }
        return 1;
    });
}

ATFiles *at_task_files(const ATTask *task, int32_t include_progress) {
    return protect<ATFiles*>(nullptr, [&] {
        const auto info = task->handle.torrent_file();
        if (!info) throw std::runtime_error("Torrent metadata is not available");
        validate_files(*info);
        const auto& layout = info->layout();
        const auto names = task->handle.get_renamed_files();
        const auto progress = include_progress ? task->handle.file_progress(lt::torrent_handle::piece_granularity)
                                               : std::vector<int64_t>{};
        ATFiles result{{}, static_cast<size_t>(layout.num_files())};
        for (const auto index : layout.file_range()) {
            if (layout.pad_file_at(index)) continue;
            const size_t offset = static_cast<int>(index);
            auto path = names.file_path(layout, index);
            if (!is_relative_file(path)) throw std::runtime_error("Invalid torrent file path");
            result.files.push_back({std::move(path), static_cast<int>(index), layout.file_size(index),
                offset < progress.size() ? progress[offset] : 0});
        }
        return new ATFiles(std::move(result));
    });
}

size_t at_files_count(const ATFiles *files) { return files->files.size(); }
size_t at_files_slot_count(const ATFiles *files) { return files->slots; }

ATFile at_files_get(const ATFiles *files, size_t index) {
    const auto& file = files->files[index];
    return {file.path.c_str(), file.index, file.size, file.verified};
}

void at_files_destroy(ATFiles *files) { delete files; }

int32_t at_task_file_range(ATTask *task, int32_t index, int64_t offset, int64_t length, int32_t prioritize) {
    return protect<int32_t>(-1, [&] {
        const auto status = task->handle.status(lt::torrent_handle::query_pieces | lt::torrent_handle::query_torrent_file);
        const auto info = status.torrent_file.lock();
        const lt::file_index_t file(index);
        if (!info || index < 0 || index >= info->num_files() || offset < 0 || length <= 0 || length > 512 * 1024) {
            throw std::runtime_error("Invalid torrent playback range");
        }
        const auto& layout = info->layout();
        if (offset >= layout.file_size(file) || length > layout.file_size(file) - offset) {
            throw std::runtime_error("Torrent playback range exceeds file size");
        }
        if (status.state == lt::torrent_status::checking_files || status.state == lt::torrent_status::checking_resume_data) return 0;
        if (status.is_seeding) return 1;
        const auto start = layout.file_offset(file) + offset;
        const auto first = static_cast<int>(start / layout.piece_length());
        const auto last = static_cast<int>((start + length - 1) / layout.piece_length());
        bool ready = true;
        for (int position = first; position <= last; ++position) {
            const lt::piece_index_t piece(position);
            if (position < status.pieces.size() && status.pieces[piece]) continue;
            ready = false;
            if (prioritize) task->handle.set_piece_deadline(piece, (position - first) * 100);
        }
        return ready ? 1 : 0;
    });
}

int32_t at_task_sequential(ATTask *task, int32_t enabled) {
    return protect<int32_t>(0, [&] {
        if (enabled) task->handle.set_flags(lt::torrent_flags::sequential_download);
        else task->handle.unset_flags(lt::torrent_flags::sequential_download);
        return 1;
    });
}

int32_t at_task_network(const ATTask *task, void *context, ATTrackerVisitor tracker, ATPeerVisitor peer) {
    return protect<int32_t>(0, [&] {
        if (tracker) {
            for (const auto& item : task->handle.trackers()) {
                tracker(context, item.url.c_str(), item.tier, item.verified);
            }
        }
        if (peer) {
            std::vector<lt::peer_info> peers;
            task->handle.get_peer_info(peers);
            for (const auto& item : peers) {
                const auto endpoint = item.remote_endpoint();
                const auto address = endpoint.address().to_string();
                peer(context, address.c_str(), endpoint.port(), item.client.c_str(), item.progress_ppm,
                    item.payload_down_speed, item.payload_up_speed);
            }
        }
        return 1;
    });
}

int32_t at_task_trackers(ATTask *task, const char *const *urls, size_t count) {
    return protect<int32_t>(0, [&] {
        const auto current = task->handle.trackers();
        std::vector<lt::announce_entry> trackers;
        for (size_t i = 0; i < count; ++i) {
            const auto match = std::find_if(current.begin(), current.end(), [&](const auto& entry) {
                return entry.url == urls[i];
            });
            if (match != current.end()) {
                trackers.push_back(*match);
            } else {
                lt::announce_entry entry(urls[i]);
                entry.tier = static_cast<uint8_t>(std::min(i, size_t(255)));
                trackers.push_back(std::move(entry));
            }
        }
        task->handle.replace_trackers(trackers);
        return 1;
    });
}

int32_t at_task_reannounce(ATTask *task) {
    return protect<int32_t>(0, [&] {
        task->handle.force_reannounce();
        return 1;
    });
}

ATBytes *at_task_checkpoint(const ATTask *task) {
    return protect<ATBytes*>(nullptr, [&] {
        const auto params = task->handle.get_resume_data(lt::torrent_handle::save_info_dict
            | lt::torrent_handle::flush_disk_cache);
        if (!params.info_hashes.has_v1() && !params.info_hashes.has_v2() && !params.ti) {
            throw std::runtime_error("Could not collect resume data");
        }
        return new ATBytes{lt::write_resume_data_buf(params)};
    });
}

const void *at_bytes_data(const ATBytes *bytes) { return bytes->bytes.data(); }
size_t at_bytes_size(const ATBytes *bytes) { return bytes->bytes.size(); }
void at_bytes_destroy(ATBytes *bytes) { delete bytes; }
