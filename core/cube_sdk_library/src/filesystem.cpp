// CUBE SDK

#include "filesystem.hpp"

const std::vector<std::string>
GetFilesUnderDirectory(
    std::string& error,
    const std::string& path)
{
    std::vector<std::string> result;
    // check if the path exists and is a directory
    if (!std::filesystem::exists(path) || !std::filesystem::is_directory(path)) {
        std::stringstream errorOutput;
        errorOutput << "path " << path << " does not exist or is not a directory";
        error = errorOutput.str();
        return {};
    }

    try {
        // iterate over all entries in the directory
        for (const std::filesystem::directory_entry& entry : std::filesystem::directory_iterator(path)) {
            // check if the entry is a regular file
            if (entry.is_regular_file()) {
                // get the full path
                result.push_back(entry.path().string());
            }
        }
    } catch (const std::filesystem::filesystem_error& e) {
        std::stringstream errorOutput;
        errorOutput << "filesystem error: " << e.what();
        error = errorOutput.str();
    }

    return result;
}

bool HasFileMatchGlob(
    std::string& error,
    const std::string& directory,
    const std::string& pattern)
{
    std::filesystem::path dirPath(directory);

    // Create a regex from the glob pattern
    // Replace '*' with '.*' for regex matching and escape other special characters
    std::string regexPattern = "^" + pattern + "$";
    regexPattern = std::regex_replace(regexPattern, std::regex("\\."), "\\.");
    regexPattern = std::regex_replace(regexPattern, std::regex("\\*"), ".*");

    std::regex fileRegex(regexPattern);

    try {
        if (!std::filesystem::exists(dirPath) || !std::filesystem::is_directory(dirPath)) {
            return false;
        }

        for (const std::filesystem::directory_entry& entry : std::filesystem::directory_iterator(dirPath)) {
            if (std::filesystem::is_regular_file(entry.path())) {
                std::string filename = entry.path().filename().string();
                if (std::regex_match(filename, fileRegex)) {
                    return true;
                }
            }
        }
    } catch (const std::filesystem::filesystem_error& e) {
        std::stringstream errorOutput;
        errorOutput << "filesystem error: " << e.what();
        error = errorOutput.str();
        return false;
    }

    return false;
}

const std::string
ReadFile(
    std::string& error,
    const std::string& fileName)
{
    std::ifstream file(fileName);
    if (!file.is_open()) {
        error = "failed to open the file";
        return "";
    }

    std::stringstream output;
    output << file.rdbuf();
    return output.str();
}

bool DeleteFile(const std::string& fileName)
{
    if (!std::filesystem::exists(fileName)) {
        return true;
    }

    if (std::filesystem::is_directory(fileName)) {
        return false;
    }

    return unlink(fileName.c_str()) == 0;
}

bool WriteFile(
    std::string& error,
    const std::string& name,
    const std::vector<std::string>& content)
{
    int fd = open(
        name.c_str(),
        O_CREAT | O_WRONLY | O_TRUNC,
        S_IRUSR | S_IWUSR | S_IRGRP | S_IROTH);
    if (fd == -1) {
        error = "unable to open file " + name;
        return false;
    }
    FILE* fout = fdopen(fd, "w");
    if (!fout) {
        error = "unable to write to " + name;
        return false;
    }

    for (std::vector<std::string>::const_iterator it = content.begin();
        it != content.end();
        it++) {
        fprintf(fout, "%s", (*it).c_str());
    }

    fclose(fout);
    return true;
}

bool WriteSecretFile(
    std::string& error,
    const std::string& name,
    const std::string& content)
{
    const std::string tmp = name + ".tmp";
    int fd = open(tmp.c_str(), O_CREAT | O_WRONLY | O_TRUNC, S_IRUSR | S_IWUSR);
    if (fd == -1) {
        error = "unable to open file " + tmp;
        return false;
    }

    // open() applies the mode only when it creates the file, not to a .tmp an earlier
    // failure left behind
    bool written = fchmod(fd, S_IRUSR | S_IWUSR) == 0;
    size_t done = 0;
    while (written && done < content.size()) {
        ssize_t n = write(fd, content.data() + done, content.size() - done);
        if (n < 0) {
            written = false;
            break;
        }
        done += n;
    }

    if (close(fd) != 0) {
        written = false;
    }
    if (!written) {
        error = "unable to write to " + tmp;
        unlink(tmp.c_str());
        return false;
    }

    if (rename(tmp.c_str(), name.c_str()) != 0) {
        error = "unable to replace " + name;
        unlink(tmp.c_str());
        return false;
    }

    return true;
}

TempFile::TempFile()
    : isValid(false)
    , fd(-1)
    , fileName("")
{
}

const TempFile
CreateTempFile()
{
    TempFile result = TempFile();

    std::filesystem::path tmpFilePath = std::filesystem::temp_directory_path() / "tmp.XXXXXX";
    // path::string() returns a copy: keep it alive, or c_str() points into a destroyed temporary
    const std::string tmpFileName = tmpFilePath.string();
    std::size_t tmpFileNameLength = tmpFileName.length() + 1;
    char* tmpFile = new char[tmpFileNameLength];
    std::strcpy(tmpFile, tmpFileName.c_str());

    int fd = mkstemp(tmpFile);
    if (fd < 0) {
        result.isValid = false;
        delete[] tmpFile;
        return result;
    }

    result.isValid = true;
    result.fd = fd;
    result.fileName = tmpFile;
    delete[] tmpFile;
    return result;
}

void CloseTempFileFd(TempFile& tmpFile)
{
    if (!tmpFile.isValid) {
        return;
    }

    if (tmpFile.fd >= 0) {
        close(tmpFile.fd);
        tmpFile.fd = -1;
    }
}

void DeleteTempFile(TempFile& tmpFile)
{
    if (!tmpFile.isValid) {
        return;
    }

    CloseTempFileFd(tmpFile);

    if (tmpFile.fileName.length() > 0) {
        unlink(tmpFile.fileName.c_str());
        tmpFile.isValid = false;
    }
}

bool CopyFile(
    std::string& error,
    const std::filesystem::path& srcPath,
    const std::filesystem::path& destPath)
{
    if (!std::filesystem::exists(srcPath) || std::filesystem::is_directory(srcPath)) {
        error = "the source file does not exist";
        return false;
    }

    // open the source file stream
    std::ifstream srcFile(srcPath, std::ios::binary);
    if (!srcFile.is_open()) {
        error = "failed to open the stream from the source file";
        return false;
    }

    // open the destination file stream
    std::ofstream destFile(destPath, std::ios::binary);
    if (!destFile.is_open()) {
        error = "failed to open the stream to the destination file";
        return false;
    }

    // stream the data from the source stream to the destination stream
    destFile << srcFile.rdbuf();

    srcFile.close();
    destFile.close();
    return true;
}
